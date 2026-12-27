---
title: "keyward slice B-3: git-data unavailable state in the web app plus tester message template"
date: 2026-12-11
slug: feat-git-data-unavailable-state-and-tester-template
branch: feat-one-shot-keyward-b3-git-data-unavailable-13891
issue: 13891
type: feature
closes: 13891
priority: P1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# keyward slice B-3: git-data unavailable state in the web app plus tester message template


## Enhancement Summary

**Deepened on:** 2026-12-11
**Inputs:** a seven-reviewer plan-review panel (typescript-reviewer, code-simplicity-reviewer, architecture-strategist,
spec-flow-analyzer re-validation, CPO, CTO devex, a full sharp-edges pass), a third CTO ruling (V1–V10), a CLO ruling
(L1), an implementation-realism pass (symbol existence, verify-the-negative, dropped-symbol self-audit) and a
learnings sweep. Halt gates 4.6–4.12 pass (User-Brand Impact, Observability, no PAT shapes, committed `.pen`,
Encryption Posture, `lint-guard-contract.py` green with 3 guards, one compliant Scope Check); 4.5, 4.55 and 4.13 do not
trigger. Every cited issue number was checked live (all OPEN); every cited AGENTS.md rule id resolves.

### Key Improvements
1. The pre-push check now runs on every replication, so data safety no longer depends on a marker the agent could
   delete, on team members sharing one tree, or on worktrees created before the deploy (V2).
2. "We've been alerted" is true by construction: every marker write and every rescue pages through one rule (V4).
3. The classifier is line-anchored and `via`-aware, covers the provision script, and cannot be forged by repo text
   (V6); a census guard covers both scripts.
4. Simpler delivery: two variants, no process record, no `spellId`, no server dedupe map; one card slot per
   conversation with an explicit clear (V7, V8).
5. Markers are host-only, per user, and removed on reap, account erasure and member removal (V1, CLO L1).

### New Considerations Discovered
- `fetchFromGitData`'s tags refspec force-overwrites local tags (`server/git-data-client.ts`), so the check uses its own
  `--no-tags` fetch into `refs/soleur-check/<W>/`.
- The notice breaks ADR-025 rules 2–4, so it gets its own ADR (provisionally ADR-348).
- The operator had no way to map `user_id_hash` to a tester; two read-only flags fix that (V10).

## Overview

Increment B-3 of keyward slice B (parent #13620, ADR-341, requirements #13762). When the git-data host
cannot serve repositories (for example its encrypted volume did not unlock after a reboot), the web app
should show a calm "temporarily unavailable, the operator has been alerted" state instead of a generic
error, and support should have a ready-to-send tester message for an unlock outage. A `.pen` wireframe
comes first. This plan closes #13891 only.

Tracing the producer showed there is no generic error today: the outage is silent, and one silent path can overwrite
a user's newer saved work when storage returns. So the plan ships three things together: a fail-closed check that
keeps that work, a quiet in-chat status card with three evidence-keyed variants, and the tester template.

## Research Insights

### Premise Validation

Checked on 2026-12-11:

- **Issues.** #13891 is OPEN, and so are its parents #13762 and #13620 and its siblings #13889 (B-1b) and #13890 (B-2). Draft PR #13975 is this branch's own PR.
- **Collision pre-check.** `collision-precheck.sh 13891` found two things. PR #13975 is this branch, so it is not a duplicate. A foreign `test-all.sh` process (pid 953538) is running in an unrelated worktree (`feat-one-shot-12885-wallclock-parity`) and does not touch this work.
- **ADR corpus.** ADR-341 (keyward) names B-3 only as "the web app's 'git-data temporarily unavailable' state". No ADR rejects an in-app availability notice. ADR-025 defines the WebSocket lifecycle-notice family that this plan extends.

**One premise is stale: "instead of a generic error".** I traced the actual producer and found no generic error. On every chat path, a git-data outage is silent to the user today:

- Only two modules dial git-data:
  - `apps/web-platform/server/git-data-client.ts` (`fetchFromGitData`, `fetchWorkspaceForExport`);
  - `apps/web-platform/server/git-data-replication.ts` (provision, `replicateToGitData`, `removeGitDataRepo`).
- **Session start.** The overlay fetch runs only on the fresh-graft path, which is taken when the worktree is absent from this host's disk (`server/ensure-workspace-repo.ts`, `if (isGitDataStoreEnabled())` block). It is fail-soft by design: the comment reads "git-data is an OVERLAY, not a hard dependency". Any error goes to `reportSilentFallback` (`feature: "ensure-workspace-repo"`, `op: "git-data-overlay"`), and the GitHub clone stands. **What the user experiences:** their workspace can open from a GitHub clone that is behind their latest saved work on git-data, with no explanation.
- **Session end.** `replicateToGitData` (`server/agent-runner.ts`, the "#5274 PR B part 2" block; `server/cc-dispatcher.ts` `replicateAndReleaseCcWorktreeLease`) swallows its failures. They are reported to Sentry under `feature: "worktree_lease"`, `op: "git_data_replication_push"`, with a generic message. **What the user experiences:** nothing. Their session's changes stay only on the web host's local disk, and a redeploy discards unreplicated trees (cutover runbook, RF7).
- **The only user-visible git-data failures today** are account deletion (`gitDataErasurePending`, `lib/legal/account-deletion-copy.ts`) and the DSAR export failure email. Both already have honest copy and are out of scope.

So the build is **additive**. It adds a detection and a notice where today there is silence. It does not replace an error.

### Property List (Phase 0.6b)

- **P1.** When the app observes that git-data is unavailable while serving a user's session, that user sees a calm, specific notice in the conversation, not silence and not a generic error.
- **P2.** The notice's claim that "the operator has been alerted" is true: the same observation that shows the notice reaches a paging route.
- **P3.** The notice neither alarms nor misleads. It says what is affected (latest saved work may not be loaded; this session's changes are not yet backed up) and promises nothing the system cannot guarantee.
- **P4.** The notice goes away once git-data answers again. It is not sticky.
- **P5.** Support has a ready-to-send tester message for an unlock outage, with an initial notice and an all-clear, and it contains no tester personal data.
- **P6.** A `.pen` wireframe exists before any UI code.

### Cut List (Phase 0.6b)

- **"Replace the generic error"** (P1). There is no generic error on chat paths, so there is nothing to replace. This is replaced by "add a notice where today there is silence".
- **A new periodic git-data probe or health endpoint** (P1, P4). The app already dials git-data at session start (fresh graft) and session end. Those observations, plus the host-side heartbeat that pages the operator, cover the properties without a new daemon. The CTO ruling for T1 decides whether a process-local record is kept.
- **Fail-closed session refusal** (P1). This would change availability, and nobody asked for it. Sessions stay fail-soft.

### Relevant files (traced)

- **Classifier precedent.** `isFirstSessionStoreMiss` in `server/ensure-workspace-repo.ts` matches exit 128 plus a phrase owned by `infra/git-data-transport-wrapper.sh`, and a test greps the wrapper source for that phrase.
- **The wrapper's refusals** (`reject()`, which prints `remote: git-data transport: <msg>` and exits 1):
  - "git-data store is not mounted at …": the volume is locked or not open;
  - "store at … is not served by …";
  - "store not verified: …";
  - "store is frozen for cutover …".
- **Host down.** ssh exits 255 with `Connection timed out` or `Connection refused`, bounded by `ConnectTimeout=8` (`server/git-auth.ts` `GIT_DATA_SSH_BOUND_OPTS`).
- **Failures that are not about availability:**
  - pin faults (`server/git-data-pin-fault.ts`);
  - `GitDataAuthorizationError`, a Supabase RPC (`server/git-data-client.ts`);
  - URL-rewrite and host-git refusals;
  - lease-fence rejects;
  - queue shed;
  - the first-session store miss.
- **Existing "unreachable" classifiers** cover other paths only: erasure (`removeGitDataRepo` returns `{status:"unreachable"}`) and DSAR (`classifyStoreFetchError` in `server/dsar-workspace-source.ts`).
- **WebSocket protocol.**
  - The `error` frame: `lib/types.ts` `WSErrorCode` union and `lib/ws-zod-schemas.ts` `errorSchema`, which must widen in lockstep.
  - The client's `case "error"` in `lib/ws-client.ts` always dispatches `clear_streams` first, so an `error` frame mid-turn ends the stream.
  - The lifecycle-notice family precedent is `context_reset` (ADR-025): the `CONTEXT_RESET_REASONS` tuple in `lib/types.ts`, the `ws-zod-schemas.ts` literal, the `ws-client.ts` case, the `lib/chat-state-machine.ts` variant, the `components/chat/chat-surface.tsx` inline render, `components/chat/chat-copy.ts` `CONTEXT_RESET_COPY`, the `server/ws-handler.ts` server-only exhaustiveness list, and `test/chat-surface-context-reset.test.tsx`.
- **Copy precedents:**
  - `BASH_UNAVAILABLE_NOTICE` (`server/sandbox-startup-classifier.ts`): "temporarily unavailable on our side … a platform issue, not a problem with your project";
  - `QUIET_WINDOW_MESSAGE` (`server/quiet-window.ts`);
  - the Today card "CTO has been notified" (`components/dashboard/failure-reason-copy.ts`);
  - the brand guide's error tone, "Honest, actionable" (`knowledge-base/marketing/brand-guide.md`, Tone Spectrum).
- **Existing paging for git-data:**
  - Sentry `sentry_alert.git_data_boot_fatal` (`infra/sentry/issue-alerts.tf`) pages on host stage `luks_reopen` and `luks_open`;
  - Better Stack `betteruptime_heartbeat.git_data_host_prd` (`infra/git-data.tf`) is host-originated, is withheld while the store is not mounted, and was armed on 2026-10-12 per `model.c4`;
  - `git_data_prd`, the web-to-port-22 TCP probe, is not armed and would stay green on a locked volume anyway;
  - no Sentry rule matches the app-side ops `git-data-overlay` or `git_data_replication_push`.
- **Feature flag.** `GIT_DATA_STORE_ENABLED` (`server/workspace-resolver.ts`, `process.env`) has been live in prd since 2026-11-05 (`model.c4` gitDataStore).
- **Tester channel.** Testers are reached in private Slack channels named `#alpha-tester-<company>` (`knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md`, "Slack channel"). `knowledge-base/support/` holds only community digests today.
- **Wireframe precedent.** `knowledge-base/product/design/chat/reconnect-resume-states.pen`, with screenshots, shows an honest inline state card in the chat.

### Institutional learnings applied

- `2026-06-16-wserrorcode-second-canonical-copy-and-mount-fetch-sibling-test-sweep.md`: a WebSocket union has a second canonical copy in `ws-zod-schemas.ts`, so sweep both.
- `best-practices/2026-06-18-shared-message-helper-appends-fixed-cta-contradicting-plan-copy.md`: assert the rendered string, not only the code. Do not route the copy through a helper that appends a call to action.
- `2026-07-15-silent-fallback-masked-a-dead-primary-for-14-days.md` and `2026-04-13-github-api-fetch-retry-undici-error-codes.md`: classify by exit code and structured fields first, and treat stderr phrases as owned contracts.
- `2026-08-04-my-probe-passed-against-the-outage-it-was-built-to-detect.md`: the classifier needs a positive control taken from the real wrapper's stderr and a real ssh refusal, not a hand-typed string.
- `2026-04-10-pencil-mcp-open-document-clears-untracked-files.md`: commit the `.pen` before reopening it with Pencil MCP.
- `2026-03-25-ux-content-review-gates-for-user-facing-pages.md`: carrying a gate forward from an earlier stage is not a design review.

### Functional overlap and stack

- **Functional overlap.** The community registries have nothing redundant. The generic incident-writing skills (`internal-comms`, `pm-crisis`) are at most wording references for the tester template.
- **Stack.** Next.js `~16.4.6`, React 19, App Router (`apps/web-platform/app/`), Vitest 4.
- **Detector.** `detect-ai-chat.mjs` printed `AI_CHAT_SCREEN=no reason=no-ai-sdk`. The change adds a notice to an existing agent chat screen, so `soleur:ai-elements` is loaded.
- **How `soleur:ai-elements` applies.** The chat runs over its own WebSocket protocol (`lib/ws-client.ts`), not `useChat`. Adopting AI Elements is therefore out of scope, which the skill allows for other chat stacks. Its **progress contract** still binds: the notice must never clear or hide the "still working" indicator. This is a further reason the notice cannot ride an `error` frame, whose client branch dispatches `clear_streams`.

## Research Reconciliation — Spec vs. Codebase

| Claim in the ask or the archived plans | Reality on `main` (traced 2026-12-11) | Plan response |
|---|---|---|
| "shows a 'temporarily unavailable' state … not a generic error" (archived plan §Host side 5) | No chat path shows any error for a git-data outage. The overlay is fail-soft and the replication failure is swallowed (see Premise Validation) | Add a notice where there is silence today. The intent of the ask (P1–P6) stands; the wording is re-read, as recorded in `decision-challenges.md` row P1 |
| "every session, clone and push fails closed, and the app shows a 'temporarily unavailable' message" (archived plan §User-Brand Impact) | Sessions continue fail-soft. Only the overlay fetch and the backup push fail, both silently | Sessions stay fail-soft (CTO T1 rejects fail-closed). The notice explains the two real consequences: a possibly stale workspace, and changes not backed up |
| "the operator has been alerted" | Host-side paging exists for the reopen failure (`git_data_boot_fatal`) and for the host heartbeat (`git_data_host_prd`). Nothing pages on what the app observes, and nothing pages on a network partition or a freeze | A new app-side Sentry rule pages on the same observation that shows the notice (CTO T4) |
| A `.pen` exists for the state | No `.pen` exists for git-data unavailability | Plan Phase 2.5 produces `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` |
| (not in the ask) | A session that opened while the overlay failed force-pushes its older line over the store's newer tip on recovery; no rescue, no host reflog (`infra/git-data-gc.sh`). Accepted residual #11716 covers the general case | Fix the overlay-failed slice in B-3, app-side and fail-closed (CTO U1, CPO C1) |
| ADR-025 names `test/ws-known-types-guard.test.ts` as the coverage guard | That file was deleted (`59f826c577`). Coverage now lives in `test/ws-zod-schemas.test.ts` (`_SchemaCovers`) and `test/chat-message-exhaustiveness.test-d.ts` | Extend the two live tests. The notice moves to a new ADR (provisionally ADR-348, V9); ADR-025 gets one Related line, and the stale pointer is corrected there |

## Problem Statement

When the git-data store is unavailable — its encrypted volume did not unlock after a reboot or replace, the host is
down, or the store is frozen for maintenance — the web app keeps working on local copies and says nothing. Three
things go wrong for the user, and today none of them is visible:

1. **A stale workspace.** A conversation that lands on a host without its worktree opens from GitHub, which can be
   behind the user's latest saved work.
2. **Changes not backed up.** A session that ends while the store is down leaves its changes on one host's disk only.
3. **Silent overwrite on recovery (the worst one).** In case 1 no rescue branch is made, because the rescue runs only
   when the overlay fetch succeeds. When the store returns, the next session-end `replicateToGitData` force-pushes the
   older line over the store's newer tip, and the host keeps no reflog to fall back on (`infra/git-data-gc.sh`). The
   CPO and spec-flow traced this; the CTO confirmed it (U1). It is the overlay-failed slice of the accepted residual
   #11716.

From B-2 onward keyward is the first unlock path, so an unlock outage can come from a new place, and B-2's own prd
window creates exactly this outage. The CPO made a calm, honest user-facing state a condition of B-2's prd window, and
made closing case 3 a condition of this plan (CPO C1).

## Proposed Solution

One classifier, one unconditional pre-push check, two host-only markers, one notice with two variants, one agent
directive, one paging function and rule, two read-only lookup flags, one template. All of it lands in this PR. The
design below is the CTO's third ruling (V1–V10 in `decision-challenges.md`), which supersedes the T and U rows where
they conflict.

1. **Pre-push check, unconditional** (V2, V3; CPO C1, C10). Inside `replicateToGitData`
   (`server/git-data-replication.ts`), on every call, after provisioning and before the step-1 rescue listing:
   - `assertNoUrlRewrite`, resolve the pin, then `git ls-remote <gitDataRemoteUrl(workspaceId)>` for
     `refs/soleur/worktrees/<W>/heads/*` and `refs/soleur/worktrees/<W>/tags/*` through `gitWithPrivateKeyAuth`.
   - Skip `soleur-store-tip-*` heads and store refs with no local ref of the same name.
   - Store tip present locally (`git cat-file -e <sha>^{commit}`): `git merge-base --is-ancestor <sha> refs/heads/<b>`;
     any non-zero exit (1 or 128) calls `createRescueBranch` at that sha. Never reset.
   - Store tip missing locally: clear `refs/soleur-check/<W>/`, then
     `git fetch --no-tags --update-shallow <url> +refs/soleur/worktrees/<W>/heads/<b>:refs/soleur-check/<W>/heads/<b>`,
     require `rev-parse` to equal the `ls-remote` sha (a mismatch throws), rescue, and clear `refs/soleur-check/<W>/` in
     `finally`. Never `fetchFromGitData` (its tags refspec overwrites live tags).
   - Tags: a store tag whose peeled commit differs from the same-name local tag gets a rescue branch at the store commit.
   - Serialized per `${workspaceId}:${worktreeId}` by an in-process keyed promise chain; `withWorkspacePermissionLock` is
     never held across network I/O.
   - A failure throws `GitDataPrePushCheckError` inside the existing `try`; the `catch` reports it with
     `op: "git_data_prepush_check_failed"` and rethrows. `GitDataReplicationOutcome` is unchanged. No main push runs.
   - Step 1 already pushes rescue heads before `main` and throws before `main` if that push fails, so the pre-outage
     tip stays reachable on a `soleur-store-tip-<sha12>` branch.
   - The rescue helpers move to a new leaf `server/git-data-rescue.ts` (`createRescueBranch`, `preserveStoreTip`,
     `isFirstSessionStoreMiss`, each taking a git-runner parameter); `ensure-workspace-repo.ts` imports them from there.

2. **Host-only markers** (V1). `server/git-data-markers.ts`:
   `gitDataMarkerPath(kind: "overlay-pending" | "backup-pending", workspaceId, worktreeId)` returns
   `join(<raw WORKTREE_ROOT>, ".soleur-markers", workspaceId.toLowerCase(), `${kind}-${hashUserId(worktreeId)}`)`. A plain
   join with no git call; throws when the root is not absolute. Outside the agent-writable workspace, per user, so a
   teammate's agent can neither fake nor hide another user's card. Markers drive only the card and the directive; data
   safety is step 1.
   - `overlay-pending`: written on a fresh graft before `fetchFromGitData`; cleared on a clean overlay outcome, or when a
     later check made zero rescues and the step-2 push succeeded.
   - `backup-pending`: written on any `replicateToGitData` throw and on a shed; cleared when the step-2 push succeeds.
   - `GitDataAuthorizationError` and the store-disabled no-op write nothing.
   - `reapWorkspace` (`server/workspace.ts`) removes `.soleur-markers/<workspaceId>`; the orphan sweep skips the dot
     directory. No backfill: pre-deploy worktrees are safe under step 1 and simply show no card.

3. **Classifier** (V6). `classifyGitDataUnavailable(err, via: "git" | "ssh")` in `server/git-data-availability.ts`
   returns `store_offline | store_frozen | host_unreachable | null`, reading stderr only (a string, or a Buffer decoded
   as utf8; no `message` fallback). Excluded classes are checked first (authorization, URL-rewrite, host-git refusal,
   pin fault, first-session miss).

   | `via` | Exit | Line must start with | Reasons |
   |---|---|---|---|
   | `git` | 128 | `remote: git-data transport: ` | `store_offline` (not mounted at, not served by, store not verified:, cannot verify the store), `store_frozen` (store is frozen for cutover) |
   | `ssh` | 1 | `remote: git-data provision: ` | the provision script's own not-mounted and frozen refusals |
   | either | 128 (git) / 255 (ssh) | `ssh: connect to host <git-data host> ` and ends in `Connection timed out`, `Connection refused` or `No route to host` | `host_unreachable` |

   A line-anchored match cannot be forged by text git echoes from the tenant's own repo (a packed-refs line holding
   every phrase classifies `null`). The classifier only sets the Sentry `reason` tag; it never decides whether to page.

4. **Paging** (V4, V10, U6). `reportGitDataUnavailable({ reason, phase, userId })` in `server/git-data-availability.ts`,
   `reason` in `store_offline | store_frozen | host_unreachable | other`, is called on EVERY marker write, so the card's
   "We've been alerted" is true by construction. Pin faults write the marker but send nothing
   (`git_data_host_key_pin_fault` already pages). A rescue sends `op: "git-data-store-tip-rescued"` with tags
   `{ phase, user_id_hash }`, the count in `extra`, never a sha.
   - **The emit.** Message path: `reportSilentFallback(null, …)` inside `Sentry.withIsolationScope` with
     `scope.clearBreadcrumbs()`, mirroring `reportGitDataPinFault` (`server/git-data-pin-fault.ts`, "MESSAGE PATH ON
     PURPOSE", #8629). Tags `{ reason, phase, user_id_hash }`, `user_id_hash = hashUserIdForSentryTag(userId)`
     (`server/observability.ts`). Never a raw id, stderr or `err.message`.
   - **The rule.** One `sentry_alert.git_data_unavailable` in `infra/sentry/issue-alerts.tf` matching
     `op in "git-data-unavailable,git-data-store-tip-rescued"`, `frequency_minutes = 180`,
     an empty trigger group (`trigger_conditions = []`: every event is eligible, the first pages at once, and
     `frequency_minutes = 180` caps it at one email per op issue per 3 h, so other users hit inside that window do not
     page and the operator reads the issue's `user_id_hash` tag values on every page; Sentry rejects
     `event_frequency_count` as a trigger, #13559 / Guard 5), email to issue_owners then
     ActiveMembers, shaped like `git_data_host_key_pin_fault`. Its description links the tester template and the
     redeploy hold.
   - **The paperwork.** The `alert-reference.json` entry is derived locally through
     `tests/scripts/lib/sentry-alert-projection.jq`, in the shape of the `git-data-host-key-pin-fault` entry (leave
     `detectorIds` as the projection emits it); `scripts/sentry-alert-reference-gate.sh` and the CI `plan_pr` job are
     the proof, not the producer. A README rule-list line and a new op-contract test.
   - **Lookup** (V10). `apps/web-platform/scripts/hash-user-id.ts --sentry-tag <uuid>` prints
     `hashUserIdForSentryTag(<uuid>)`; `scripts/sentry-issue.sh --tag-values <issue> <key>` lists an issue's tag values
     (Sentry `GET /issues/{id}/tags/{key}/values/`). Both read-only, both tested.

5. **Notice and delivery** (V7, V8). The frame is a state snapshot:
   `{ type: "workspace_storage_notice", variant: "stale_workspace" | "backup_failed" | null, conversationId }`.
   - `variant` is the strongest marker present for this user's worktree: `stale_workspace` (overlay-pending) over
     `backup_failed` (backup-pending), else `null`.
   - Sent only after `session_started` or `session_resumed` for that `conversationId` has gone out on the socket (the
     client sets `realConversationIdRef` there; an earlier frame would be dropped).
   - Every session start or reattach sends the current state, `null` included. At session end, `backup_failed` on
     failure (if `sendToClient` reports the socket open) and `null` when this call cleared a marker.
   - No `spellId`, no server dedupe map, no process record, not buffered, not in `BUFFERED_FRAME_TYPE_MAP`.
   - Client: its own `case "workspace_storage_notice"` in `lib/ws-client.ts` (not the `stream_event` fall-through) that
     drops a frame whose `conversationId` differs from `realConversationIdRef.current`; a `ChatAction` in
     `lib/ws-client.ts`; the reducer keeps one card slot per `conversationId` (replace; `null` removes); it never
     dispatches `clear_streams` and never touches `streamState`.
   - Render: `components/chat/chat-surface.tsx`, a quiet status card (`role="status"`, `aria-live="polite"`, no
     colour-only meaning, `data-message-type="workspace_storage_notice"`, wraps at 375px). While `stale_workspace` shows,
     the reconnect strip says only "Continuing…", without "workspace restored" (CPO C9).
   - Copy: `components/chat/chat-copy.ts` `WORKSPACE_STORAGE_NOTICE_COPY: Record<"stale_workspace" | "backup_failed",
     {title, body}>`, verbatim from `## Domain Review`.

6. **Agent directive** (U4, V5, V8). Two fixed constants, `Record<WorkspaceStorageNoticeVariant, string>`, appended to
   the system prompt like `BASH_UNAVAILABLE_PROMPT_DIRECTIVE` (`server/cc-dispatcher.ts`) on every prompt built while
   the marker holds, in both runners. Both say not to claim work is saved or backed up and to describe the cause only as
   "temporarily unavailable on our side". `stale_workspace` adds: recently saved files may be missing, do not recreate
   or restore them without asking; branches named `soleur-store-tip-*` hold work saved earlier, show the difference and
   merge only after the user agrees.

7. **Tester template** (T5, CPO C5, C6, C8). `knowledge-base/support/templates/git-data-unavailable-tester-message.md`:
   a scope-guard header, a planned-maintenance pre-notice, an initial notice, an update, and two all-clears. Template
   fields (`{{…}}`) only, no tester data. 3a says "ask Soleur in chat to bring back the work saved before the outage"
   where a rescue happened (V5).

8. **Docs.**
   - New ADR via `soleur:architecture create 'WS workspace state notice: server-state frame re-sent on session start'`
     (V9); ADR-025 gets one Related line saying `workspace_storage_notice` is outside its family.
   - `git-data-luks-cutover-5274.md`: link the template from § "The boot reopen failed", correct "## What users see",
     and add the outage flow: page, `scripts/sentry-issue.sh --tag-values`, `hash-user-id.ts --sentry-tag`, message the
     matches; redeploy hold `gh workflow disable web-platform-release.yml`, re-enable after 15 minutes of healthy
     storage plus one quiet session end (V5). No SSH.
   - `alpha-tester-onboarding.md` § "Slack channel": link the template.
   - Comments on #11716 (the overlay-failed slice and every recovery push are now checked) and #13890 (B-3 in prd before
     B-2's prd window). One follow-up issue for the card on surfaces without a chat socket (U5).

## Technical Considerations

- **Inert by default.** Nothing runs unless `GIT_DATA_STORE_ENABLED=true`. No runtime flag (T6).
- **Fail-closed on data, fail-soft on availability.** The check can stop a session-end push; it never blocks a user
  path. Cost in the usual case: one `ls-remote` inside the existing replication slot, no fetch.
- **No new autonomous surface.** No probe, timer, daemon or cron.
- **No per-process state.** The record is cut (V8); markers are files inside the worktree generation and are
  host-local by design. They do NOT survive a redeploy as-is (CTO ruling D1, amending V5): each deploy mounts a fresh
  generation (`infra/ci-deploy.sh`, under `WORKTREE_HOST_ROOT=/mnt/data/worktrees`) and reaps the old one, so a
  redeploy discards unmarked trees and every `overlay-pending` card. A generation holding any `backup-pending` marker
  is retained on disk, unreachable by the app, and paged as `generation_retained_backup_pending`. Deleting a retained
  generation destroys the only copy and is `Operator-reserved:`. A follow-up (#13997) adds a merge-pipeline
  workflow that backs up the marked trees of a retained generation.
- **Progress contract** (`soleur:ai-elements`). The card never clears or hides the working indicator (mid-stream test).
- **Rolling deploy.** An old client drops the unknown frame at the zod boundary.
- **Two dispatch paths.** Census allowlist is exactly `server/cc-dispatcher.ts` and `server/agent-runner.ts`; the
  other `ensureWorkspaceRepoCloned` importers are listed as excluded.
- **Delegated and team sessions.** Markers are per (workspace, user); the notice goes to the chatting userId and says
  "this project".
- **Accepted residuals.** A harmless local rebase makes a rescue branch and a page (V2 dissent). A user whose tree is
  already on disk learns of an outage at session end (V8 dissent). The card clears one session after a rescue; Slack
  closes the loop (V5 dissent, X1).

## Files to Create

- `apps/web-platform/server/git-data-availability.ts` — classifier, `reportGitDataUnavailable`, variant resolver,
  directive constants.
- `apps/web-platform/server/git-data-markers.ts` — marker path, write, clear, read.
- `apps/web-platform/server/git-data-rescue.ts` — leaf module for the rescue helpers.
- `apps/web-platform/test/git-data-availability.test.ts` — classifier table per `via`, line anchoring, forged
  packed-refs line → `null`, excluded classes; census of both scripts' `reject "` lines against the mapping plus
  `GIT_DATA_UNCLASSIFIED_REJECTS`; message-path emit with `user_id_hash` surviving; one emit per marker write; pin
  faults emit nothing.
- `apps/web-platform/test/git-data-availability-real-git.test.ts` — positive control: real git against a stub
  transport printing each wrapper reject, real ssh provision refusal, real ssh to a released port.
- `apps/web-platform/test/git-data-replication-prepush-check.test.ts` — real git, SHALLOW `file://` store: store
  ahead, diverged, fast-forward (no rescue), moved tag, fetch landing nothing (throws, no main push, backup marker
  written, `git_data_prepush_check_failed` reported), concurrent calls serialized; the pre-outage tip stays referenced.
- `apps/web-platform/test/git-data-markers.test.ts` — path shape, non-absolute root throws, root under a
  `workspaceTenantDenyRoots()` entry, orphan sweep skips it, `reapWorkspace` removes it.
- `apps/web-platform/test/workspace-storage-notice-dispatch.test.ts` — sent after `session_started` (ordering, new
  conversation); state on every start and reattach including `null`; live `backup_failed` only with an open socket;
  `null` when a marker clears; flag off writes and sends nothing; directive present per variant (section-scoped
  assertion) and absent otherwise; census allowlist.
- `apps/web-platform/test/chat-surface-workspace-storage-notice.test.tsx` — exact strings, banned words, `role="status"`,
  `streamState` unchanged mid-stream, mismatched `conversationId` renders nothing, one slot per conversation, `null`
  removes, no horizontal overflow at 375px, reconnect strip says only "Continuing…" while `stale_workspace` shows.
- `apps/web-platform/test/sentry-git-data-unavailable-alert-op-contract.test.ts` — emitter constants IMPORTED equal the
  rule's op list; frequency 180, an empty trigger group (`trigger_conditions = []`), route, `alert-reference.json` entry.
- `apps/web-platform/test/hash-user-id-sentry-tag.test.ts` and a `scripts/sentry-issue.sh --tag-values` test.
- `knowledge-base/support/templates/git-data-unavailable-tester-message.md` — the tester Slack template.
- `knowledge-base/engineering/architecture/decisions/ADR-348-ws-workspace-state-notice-server-state-frame-re-sent-on-session-start.md` (ordinal re-derived from
  `origin/main` on 2026-12-11, highest ADR-343; `soleur:ship` re-verifies) — via `soleur:architecture create`.
- `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` and
  `knowledge-base/product/design/chat/screenshots/git-data-unavailable-notice-*.png` — committed in plan Phase 2.5.

## Files to Edit

- `apps/web-platform/server/git-data-replication.ts` — the check, the keyed serialization, `GitDataPrePushCheckError`
  and its `catch` branch, marker writes and clears, paging calls.
- `apps/web-platform/server/ensure-workspace-repo.ts` — overlay marker write before the fetch and clear on clean
  outcomes; rescue helpers imported from `git-data-rescue.ts`; `isFirstSessionStoreMiss` re-exported.
- `apps/web-platform/server/cc-dispatcher.ts` — notice after `session_started`/`session_resumed`; live session-end
  notice in `replicateAndReleaseCcWorktreeLease` (`catch (err)`); the directive append.
- `apps/web-platform/server/agent-runner.ts` — the same on the legacy runner.
- `apps/web-platform/server/workspace.ts` — `reapWorkspace` removes `.soleur-markers/<workspaceId>`.
- `apps/web-platform/server/account-delete.ts` — `deleteAccount` removes the user's markers in every workspace they
  belong to, including the `workspace_has_members` retained branch; a failed delete reports the 8-hex hash prefix and
  does not stop erasure (CLO L1).
- `apps/web-platform/server/workspace-membership.ts` — `removeWorkspaceMember` removes the member's markers (CLO L1).
- `apps/web-platform/server/ws-handler.ts` — server-only outbound exhaustiveness list.
- `apps/web-platform/lib/types.ts` — `WORKSPACE_STORAGE_NOTICE_VARIANTS = ["stale_workspace", "backup_failed"] as const`
  and the `WSMessage` variant (`variant` nullable).
- `apps/web-platform/lib/ws-zod-schemas.ts` — `z.enum(WORKSPACE_STORAGE_NOTICE_VARIANTS).nullable()` (`_SchemaCovers`).
- `apps/web-platform/lib/ws-client.ts` — the `case` arm with the conversation filter, and the `ChatAction`.
- `apps/web-platform/lib/chat-state-machine.ts` — the `ChatMessage` variant carrying `conversationId`.
- `apps/web-platform/components/chat/chat-surface.tsx` — the status card and the reconnect-strip wording rule.
- `apps/web-platform/components/chat/chat-copy.ts` — `WORKSPACE_STORAGE_NOTICE_COPY`.
- `apps/web-platform/scripts/hash-user-id.ts` — `--sentry-tag`.
- `scripts/sentry-issue.sh` — `--tag-values <issue> <key>`.
- `apps/web-platform/test/ws-zod-schemas.test.ts`, `apps/web-platform/test/chat-message-exhaustiveness.test-d.ts` —
  coverage for the new variant.
- `apps/web-platform/test/git-data-replication.test.ts`, `apps/web-platform/test/git-data-host-key-pin.test.ts`,
  `apps/web-platform/test/git-data-pin-fault-event.test.ts` — existing mocked suites updated for the check's
  `ls-remote` call order and the marker helper.
- `apps/web-platform/infra/sentry/issue-alerts.tf`, `apps/web-platform/infra/sentry/alert-reference.json`,
  `apps/web-platform/infra/sentry/README.md` — the rule and its paperwork.
- `knowledge-base/engineering/architecture/decisions/ADR-025-ws-lifecycle-notice-event-family.md` — one Related line.
- `knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md` — template link.
- `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md` — template link, corrected "What users
  see", outage flow, redeploy hold.

Any other consumer the union-widening sweep finds is added at work time (`cq-union-widening-grep-three-patterns`):
`"workspace_storage_notice"`, `WSMessage["type"]` switches and `msg.type ===` chains over `lib/`, `components/`,
`server/`, `e2e/`, `test/`; then `tsc --noEmit`.

## Implementation Phases

0. **Load `soleur:typescript-node`, `soleur:nextjs-react`, `soleur:ai-elements`.** Read the `.pen` screenshots.
1. **Data safety, reviewable alone** (`fix(data-safety):` commits; the PR body names the SHA range). RED:
   `git-data-replication-prepush-check.test.ts`, `git-data-markers.test.ts`. GREEN: `git-data-rescue.ts`,
   `git-data-markers.ts`, the check in `git-data-replication.ts`, the overlay marker in `ensure-workspace-repo.ts`,
   `reapWorkspace`. Guard 3 matrix. Nothing else ships without this (CPO C10).
2. **Classifier and paging function (TDD).** `git-data-availability.test.ts` and the real-git control RED, then the
   module and its calls at every marker write. Guard 1 matrix.
3. **Rule and lookup.** Op-contract test RED, then the rule, `alert-reference.json`, README; `--sentry-tag` and
   `--tag-values` with tests. Guard 2 matrix.
4. **Wire frame and client.** zod, exhaustiveness and RTL tests RED, then types, zod, ws-client, state machine, surface,
   copy.
5. **Server wiring and directive.** Dispatch tests RED (ordering, census), then `cc-dispatcher.ts`, `agent-runner.ts`,
   `ws-handler.ts`.
6. **Support and docs.** Template, runbooks, new ADR and the ADR-025 line, the #11716 and #13890 comments, the
   follow-up issue.
7. **Verify.** In `apps/web-platform`: `npx next typegen && npx tsc --noEmit`; the targeted vitest files above plus
   `test/ws-protocol.test.ts`, `test/chat-surface-context-reset.test.tsx`, the existing `test/git-data-replication*.test.ts`
   and `test/ensure-workspace-repo*.test.ts`; from the repo root `bash plugins/soleur/test/c4-count-parity.test.sh` and
   `bash scripts/sentry-alert-reference-gate.sh`. Not the full battery on the shared host.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - An `error`-shaped notice that ends the reply they are reading mid-turn.
  - A notice that says their work is safe when the session's changes exist only on one web host's disk. A redeploy then discards them, and the user was told not to worry.
  - A notice on every git hiccup (a false outage) that trains the tester to ignore it.
  - Silence: the classifier misses the real wrapper phrase, and the user again opens a stale workspace with no explanation.
  - **Their newer saved work silently overwritten when storage returns** (CPO C1): a session that started on a stale clone force-pushes over the store tip, which the host's gc then prunes. The unconditional pre-push check (Proposed Solution step 1, Guard 3) is the guard; `soleur:engineering:review:user-impact-reviewer` must name this path at review.
  - A notice in the wrong conversation, or one that never reaches a user whose socket closed at session end.
  - An agent that tells the user "your work is saved" while the card says the opposite.
  - A missing card after a host move (scope-out, tracked with #13992). Markers are host-local, so when the worktree
    lease moves to another web host the card is missing on resume, and the `backup-pending` marker (with the unsaved
    tree) stays on the old host.
  - A missing card after a web redeploy (pre-existing; scope-out, tracked with #13997). Markers live inside the
    worktree generation. After a redeploy, a user whose last save failed gets a fresh clone with no backup_failed card
    and no directive, and the only copy sits in a retained generation the app cannot reach. Mitigation:
    `generation_retained_backup_pending` pages, the git-data runbook's 'Hold web redeploys while storage is down'
    disables releases at the first page, and retained generations are Operator-reserved.
- **If this leaks, the user's data is exposed via:**
  - The new Sentry event or log line, if it carried a raw user id, workspace id, repository path or git stderr. The design emits only a reason enum, a phase and `user_id_hash` (`hashUserIdForSentryTag`, a peppered HMAC), on the message path inside a forked isolation scope with breadcrumbs cleared.
  - A marker filename (a keyed hash of the user id) left behind after account erasure or member removal; both paths delete it (CLO L1).
  - The tester template, if a filled-in copy with a tester's name were committed. The template has template fields (`{{…}}`) only, and `alpha-tester-onboarding.md` already forbids committing tester identifiers.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** this increment inherits the parent plan's threshold. With two alpha testers, one tester told "your work is safe" who then loses a session's changes is a single incident that ends trust. The copy is the brand surface here, so the CPO signs off at plan time and `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "Sentry issue alert sentry_alert.git_data_unavailable on op in (git-data-unavailable, git-data-store-tip-rescued) (new); the existing host-side git_data_boot_fatal (stage luks_reopen) and Better Stack git_data_host_prd heartbeat stay as the host-originated signals"
  cadence: "one event per classified unavailability (a marker that stays after the failure; the overlay marker written before each fetch is not paged) or rescue; the first event of an issue pages at once (empty trigger group), then at most every 180 minutes per issue"
  alert_target: "operator email (issue_owners -> ActiveMembers)"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf (applied on push to main by .github/workflows/apply-sentry-infra.yml; checked live by scripts/sentry-alert-live-fidelity.sh)"

error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), message-path capture with tags {reason, phase, user_id_hash}; a failed pre-push check also reports op git_data_prepush_check_failed through the existing replication catch; pino error lines (level 50) mirrored to Better Stack Logs"
  fail_loud: "Sentry issue plus the alert email; the user sees the inline workspace_storage_notice at the next session start or live at session end"

failure_modes:
  - mode: "git-data volume locked or not mounted after a reboot or replace (store_offline)"
    detection: "marker write on the app's own overlay or replication failure; classifier tags reason store_offline from a 'remote: git-data transport: ' or 'remote: git-data provision: ' line (layer 2 pino->Sentry, message path); host-side luks_reopen fatal also fires"
    alert_route: "sentry_alert.git_data_unavailable and sentry_alert.git_data_boot_fatal to operator email"
  - mode: "git-data host down or partitioned (host_unreachable)"
    detection: "marker write; classifier tags host_unreachable from an anchored 'ssh: connect to host <git-data host>' line (layer 2 pino->Sentry, message path)"
    alert_route: "sentry_alert.git_data_unavailable to operator email; git_data_host_prd heartbeat lapses about 6 minutes later"
  - mode: "store frozen for cutover (store_frozen)"
    detection: "marker write; classifier tags store_frozen (layer 2 pino->Sentry, message path)"
    alert_route: "sentry_alert.git_data_unavailable to operator email (accepted: pages the operator running the freeze)"
  - mode: "any other backup failure or shed (reason other)"
    detection: "backup-pending marker write in replicateToGitData (layer 2 pino->Sentry, message path)"
    alert_route: "sentry_alert.git_data_unavailable to operator email"
  - mode: "recovery push would rewind or replace a newer store tip"
    detection: "unconditional pre-push check; a non-ancestor store tip or moved tag creates a soleur-store-tip-<sha12> rescue head and emits op git-data-store-tip-rescued; a failed check throws GitDataPrePushCheckError and skips the main push (layer 2 pino->Sentry, message path)"
    alert_route: "sentry_alert.git_data_unavailable to operator email; tester recovers the work in chat (V5)"
  - mode: "classifier drift: a script rewords or adds a reject"
    detection: "census test over git-data-transport-wrapper.sh and git-data-provision.sh fails in CI"
    alert_route: "red CI check on the PR that changes the script"
  - mode: "rule drift: emitter op renamed without the rule"
    detection: "sentry-git-data-unavailable-alert-op-contract.test.ts fails in CI; sentry-alert-live-fidelity.sh flags a live mismatch daily"
    alert_route: "red CI check; scheduled drift issue"
  - mode: "a web redeploy retains a worktree generation holding a backup-pending marker (D1): the unsaved changes are on disk but unreachable by the app"
    detection: "infra/ci-deploy.sh worktrees_luks_emit generation_retained_backup_pending: direct Sentry store POST (message 'worktrees LUKS generation_retained_backup_pending', tags feature workspaces-luks, op workspaces-luks-drift; warning, error when 3 or more are retained, when any is retained as probe_failed, ws_probe_failed or delete_failed, when delete_failed_count > 0, when any is older than 30 days, or when an except-mode reap container exits non-zero (reap_rc=<n> retained=unknown)) plus a 'WORKTREES_LUKS: reason=generation_retained_backup_pending' journald line and the 'WORKTREES_REAP' summary line (delete_failed_count) shipped through Vector (layer 3, journald -> Better Stack). The direct store POST is a host-side emit, not a numbered layer"
    alert_route: "sentry_alert.workspaces_luks_drift to operator email; runbook git-data-luks-cutover-5274.md 'Hold web redeploys'"
  - mode: "a fresh clone finds more than 256 rescue heads in the store and fetches none (D3), or its rescue-heads fetch fails: set-aside work is not local, overlay-pending stays"
    detection: "over cap: warn 'git-data rescue heads over cap' (op git-data-rescue-heads-over-cap, count, max, user_id_hash; layer 2 pino to Better Stack); fetch failure: message-path reportSilentFallback feature git-data-client op git-data-rescue-heads-fetch with hashed ids and exit facts (layer 2 pino->Sentry); both page git-data-unavailable reason other, phase session_start"
    alert_route: "sentry_alert.git_data_unavailable to operator email; runbook reason=other companion queries"
  - mode: "a session-end save under overlay-pending cannot bring the store-only heads in (D5): the fetch fails or there are more than 256; the card stays"
    detection: "fetch failure: message-path reportSilentFallback feature worktree_lease op git_data_store_heads_fetch (hashed ids, exit facts; layer 2 pino->Sentry); over cap: message-path op git_data_store_heads_over_cap ('too many store-only heads', count, max) plus a git-data-unavailable page reason other, phase session_end"
    alert_route: "over cap: sentry_alert.git_data_unavailable to operator email; fetch failure: Sentry issue on the op (the marker was already paged at session start)"

logs:
  where: "pino error line, level 50, from reportSilentFallback (feature git-data-availability, ops git-data-unavailable and git-data-store-tip-rescued, tags reason, phase, user_id_hash) shipped by Vector to Better Stack Logs source soleur-inngest-vector-prd; Sentry event"
  retention: "Better Stack Logs source retention; Sentry project retention"

discoverability_test:
  command: grep -c '"name": "git-data-unavailable"' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "1"
```

## Encryption Posture

The `.tf` edit adds a Sentry alert rule; the code adds empty marker files on the existing worktree mount. No new store
and no new connection.

```yaml
at_rest:
  - store: "none new — Sentry events land in the existing web-platform project; marker files are empty files on the existing LUKS-encrypted worktree mount (/mnt/data/worktrees)"
    mechanism: "provider-managed:Sentry EU (de.sentry.io) for events; existing LUKS volume for the worktree mount"
    evidence: "knowledge-base/engineering/architecture/diagrams/model.c4 sentry system description (DE residency); infra/ci-deploy.sh WORKTREE_HOST_ROOT=/mnt/data/worktrees"
    defends_against: "nothing new; events carry only a reason, a phase and a user_id_hash; marker names carry a keyed hash"
    does_not_defend: "a compromised Sentry account or host learning that a hashed user saw a storage outage at a time"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:no new store is introduced"
in_transit:
  - connection: "web app -> Sentry ingest (existing); web app -> git-data ls-remote and fetch over the existing pinned SSH transport"
    enforced_at: "apps/web-platform/sentry.server.config.ts; server/git-auth.ts GIT_DATA_SSH_BOUND_OPTS and the host-key pin"
    tls: "HTTPS, TLS 1.2+ (Sentry); SSH with a pinned host key (git-data)"
    cert_verification: "on"
    does_not_defend: "a compromised Sentry ingest endpoint or git-data host"
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — reject census over both scripts

**Property.** Every uncommented `reject "…"` line in `apps/web-platform/infra/git-data-transport-wrapper.sh` and
`apps/web-platform/infra/git-data-provision.sh` is either mapped to a reason by the classifier or listed in
`GIT_DATA_UNCLASSIFIED_REJECTS`, and every mapped phrase still appears in its script. A new or reworded refusal turns CI
red instead of going untagged.

**Assembly.** The exported phrase tables and `GIT_DATA_UNCLASSIFIED_REJECTS` from `server/git-data-availability.ts`
(the only matcher inputs), and the two real script files. The test iterates the EXPORTED arrays, never a re-typed list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reword the wrapper's "git-data store is not mounted at" reject | RED |
| 2 | Add a new `reject "…"` line to either script, unmapped and unlisted | RED |
| 3 | Make the test iterate an empty array (it asserts at least 5 mapped phrases and both files read) | RED |
| 4 | Comment out a script `reject` line but leave the text in a comment | RED (only uncommented lines count) |
| 5 | Harness: replace a script read with a fixture string | RED (the test asserts the real paths and a `reject()` definition) |
| 6 | Drop the line anchor so a phrase matches anywhere in stderr | RED (the forged packed-refs positive control must classify `null`) |
| 7 | Must-PASS: the real scripts, unmodified | GREEN |

### Guard 2 — paging rule matches the emitter

**Property.** The one Sentry rule that makes "We've been alerted" true matches exactly the ops the emitter sends, on the
message path, and routes to email; every marker write emits exactly one event.

**Assembly.** `GIT_DATA_UNAVAILABLE_FEATURE` and `GIT_DATA_PAGING_OPS` exported from `server/git-data-availability.ts`;
the comment-stripped `sentry_alert.git_data_unavailable` block across every `.tf` file in `infra/sentry/`; its
`alert-reference.json` entry; and `reportGitDataUnavailable`, called by the marker writer.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the rule's op list to drop `git-data-store-tip-rescued` | RED |
| 2 | Delete the rule block (the test finds exactly one block) | RED |
| 3 | Add a second `sentry_alert` matching the same op (double page) | RED |
| 4 | Switch the emitter to `reportSilentFallback(new Error(…))` | RED (first argument must be `null`, inside `withIsolationScope`) |
| 5 | Write a backup-pending marker without calling `reportGitDataUnavailable` | RED (unit test counts one emit per write) |
| 6 | Comment out the `tagged_event` filter line | RED (HCL comments stripped before matching) |
| 7 | Must-PASS: the committed rule plus reference entry, frequency 180, an empty trigger group (`trigger_conditions = []`), issue_owners → ActiveMembers | GREEN |

### Guard 3 — no recovery push over a newer store tip

**Property.** `replicateToGitData` never runs its main `--force` push unless every store head and tag in the user's
namespace that has a same-name local ref is an ancestor of (or equal to) the local ref, or is referenced by a
`soleur-store-tip-<sha12>` rescue head pushed in step 1. This holds whether or not any marker exists.

**Assembly.** The chokepoint is `replicateToGitData`, which every caller (cc runner, legacy runner, scheduled runs)
passes through. The test drives the real function against a real SHALLOW `file://` store.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Invert the ancestry argument order | RED (store-ahead case loses the tip) |
| 2 | Check only the primary branch | RED (second diverged branch case) |
| 3 | Gate the check on the overlay marker | RED (a case with no marker and a newer store tip) |
| 4 | Skip tags | RED (moved-tag case) |
| 5 | Treat a fetch that lands nothing as "passed" | RED (must throw `GitDataPrePushCheckError`, no main push) |
| 6 | Use `fetchFromGitData` for the check | RED (a live local tag is overwritten) |
| 7 | Harness: fake git instead of real git | RED (the test reads the bare store with `git for-each-ref`) |
| 8 | Must-PASS: shallow fast-forward case pushes with no rescue | GREEN |

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/sentry/issue-alerts.tf` gains one `sentry_alert.git_data_unavailable` in the existing Sentry
root. It uses the provider pin already in that root, adds no new variables and no secrets.

### Apply path

`.github/workflows/apply-sentry-infra.yml` applies it automatically on push to `main` (full-root plan, `paths:`
`infra/sentry/**`). `scripts/sentry-alert-live-fidelity.sh` then verifies the live rule field-for-field against
`alert-reference.json`. Nobody applies it by hand. There is no downtime and the blast radius is one additive alert
rule.

### Host fan-out

None. No `terraform_data` provisioner or host is touched.

### Distinctness / drift safeguards

`sentry-destroy-required` does not fire because the change is additive. Live drift is caught by the daily
`sentry-alert-live-fidelity.sh` and `scheduled-sentry-alert-drift.yml`.

### Vendor-tier reality check

`sentry_alert` issue alerts are already used dozens of times in this root, so no tier gate applies.

## Architecture Decision (ADR/C4)

### ADR

A new ADR (V9): `soleur:architecture create 'WS workspace state notice: server-state frame re-sent on session start'`.
The notice is re-sent on every session start, persists across turns, carries no `reason` and reflects server state,
which breaks ADR-025 rules 2-4, so it is not a member of that family. ADR-025 gets one Related line saying
`workspace_storage_notice` is outside its family. The Sentry rule sits in the existing ADR-031 root.

### C4 views

No C4 impact. Each of the following was checked against `model.c4`, `views.c4` and `spec.c4`:

- **External human actors.**
  - The tester is `betaContact` ("Beta Tester / Prospect").
  - The operator is `founder`.
  - No new actor is added.
  - The Slack message is a support artifact, and the operator sends it through the existing channel.
- **External systems.**
  - `sentry` exists.
  - `betterstack` exists.
  - The git-data store is `gitDataStore`, which exists.
- **Containers touched.** `webapp`, `api` and `claude` exist.
- **Relationships.** Each exists and none changes:
  - `claude -> gitDataStore` (bare repo data);
  - `webapp -> sentry` (exceptions and warnings through the SDK);
  - `sentry -> founder` ("Pages the operator"; `issue-alerts.tf` is named the authoritative list, with no rule count embedded).
- **Count check.** `plugins/soleur/test/c4-count-parity.test.sh` counts only `sentry_cron_monitor` and is unaffected by a new `sentry_alert`. Phase 7 runs it to confirm.

### Sequencing

None. The change is true when it merges.

## Stack Skills

- `soleur:typescript-node` — server modules and tests (ESM, strict tsconfig, Biome defaults).
- `soleur:nextjs-react` — `apps/web-platform` (Next.js ~16.4.6, React 19, App Router). The change adds no route, no
  Server Function and no `"use client"` boundary; the card renders inside the existing client `chat-surface.tsx`.
  Verification: `npx next typegen && npx tsc --noEmit`.
- `soleur:ai-elements` — progress contract only. The chat is a custom WebSocket protocol, not the AI SDK
  (`AI_CHAT_SCREEN=no reason=no-ai-sdk`), so no AI Elements component is installed; the card must keep the working
  indicator visible and announce through `role="status"` / `aria-live="polite"`.

## Open Code-Review Overlap

5 open scope-outs touch planned files (checked 2026-12-11 against 102 open `code-review` issues):

- #3243 (decompose `cc-dispatcher.ts`) — **acknowledge**: a separate refactor; B-3 adds two small call sites and a
  directive constant beside the existing `BASH_UNAVAILABLE_PROMPT_DIRECTIVE`, which the decomposition can move.
- #3242 (`tool_use` WS event lacks a raw name field) — **acknowledge**: a different frame; no shared change.
- #3374 (emit `slot_reclaimed` WS frame) — **acknowledge**: a separate lifecycle frame; B-3's ADR-025 note makes the
  family pattern easier to follow for it.
- #2191 (`clearSessionTimers` helper in `ws-handler.ts`) — **acknowledge**: B-3 only extends the outbound
  exhaustiveness list.
- #3280 (reducer-driven history fetch in `ws-client.ts`) — **acknowledge**: B-3 adds one `case` arm; no history-fetch
  change.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "A `.pen` wireframe first (`wg-ui-feature-requires-pen-wireframe`)" [issue #13891] | Files to Create: `git-data-unavailable-notice.pen` + screenshots (Phase 2.5) | mapped |
| 2 | "then the UI state shown when git-data is unavailable instead of a generic error." [issue #13891] | Proposed Solution steps 1, 4, 5, 7, 9; Files to Edit client and server entries | mapped (re-read as "where today there is silence", decision P1) |
| 3 | "A tester message template (support domain) for an unlock outage." [issue #13891] | Files to Create: `knowledge-base/support/templates/git-data-unavailable-tester-message.md` | mapped |
| 4 | "Copy reviewed (CPO / copywriter) so the message neither alarms nor misleads." [issue #13891] | Domain Review: Product/UX Gate (CPO sign-off, copywriter) ; banned-word and exact-string tests | mapped |
| 5 | "the git-data temporarily unavailable, the operator has been alerted" state [brief] | Proposed Solution step 6 (paging rule), CPO C3 postmerge AC | mapped |
| 6 | "Trace the ACTUAL producer of today's git-data-unavailable error in apps/web-platform ... before designing" [brief] | Research Insights: Premise Validation and Relevant files (traced) | mapped |
| 7 | "This PR closes #13891 only (not #13762)." [brief] | Frontmatter `closes: 13891` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Classifier, notice wiring, wire frame, chat-copy, render | asks 2, 5 | asked |
| Sentry rule, alert-reference, README, op-contract test, `reportGitDataUnavailable` | ask 5 ("the operator has been alerted") | asked |
| `--sentry-tag` and `--tag-values` lookup flags | — | inferred — justification: the template must reach exposed testers only; without them the operator cannot map `user_id_hash` to a tester (CTO V10) |
| Tester template, onboarding and runbook links | ask 3 | asked |
| `.pen` and screenshots | ask 1 | asked |
| Unconditional pre-push check, `git-data-rescue.ts` | — | inferred — justification: safety. Without it recovery destroys the sole copy of a tester's work and the card's "we won't overwrite newer saved work" is false (CPO C1, C10; CTO V2) |
| Host-only markers, reap and erasure clean-up | — | inferred — justification: the per-user evidence the card and directive need (V1); erasure duty per CLO L1 |
| Agent system-prompt directive | — | inferred — justification: ask 4's "neither misleads" contract; the agent would otherwise contradict the card (CTO U4) |
| New ADR and ADR-025 Related line | — | inferred — justification: the notice breaks ADR-025 rules 2-4 (CTO V9) |
| Runbook "What users see" correction and redeploy hold | — | inferred — justification: the page lands in that runbook section; it currently states users see nothing, which the plan makes false (CCO, CTO U5) |
| #11716 and #13890 comments, follow-up issue for non-chat surfaces | — | inferred — justification: `wg-when-deferring-a-capability-create-a` and the CTO U1 ordering constraint |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 44 | Estimated changed lines: ~1,400 (about 55% tests; V8 cut about 150-200, V2/V10/L1 added about 250)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the file and line thresholds trip, but the data-safety check (Phase 1) is the condition
  that makes the notice text honest (CPO C1/C2), so splitting it out would ship a notice whose wording is false, or a
  fix nobody can see. Ruled by CTO agent, 2026-12-11 (U1): fix in B-3. The work phase keeps the data-safety commits
  first and separately reviewable (Phase 1, `fix(data-safety):`, SHA range in the PR body). CPO fallback (C10): if
  review drags on those commits, split them into a first PR; the card never ships without them.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] **Data safety (CPO C1, C10; V2, V3; Guard 3).** `test/git-data-replication-prepush-check.test.ts` passes against
  real git and a SHALLOW `file://` store: store ahead, diverged, fast-forward (no rescue), moved tag, a fetch landing
  nothing (throws `GitDataPrePushCheckError`, no main push, backup marker written, `git_data_prepush_check_failed`
  reported), two concurrent calls on one worktree serialized; after recovery the pre-outage store tip is still
  referenced (`git for-each-ref` on the bare store). Implementation: `server/git-data-replication.ts` (check before the
  step-1 rescue listing) and `server/git-data-rescue.ts`. These commits are `fix(data-safety):` and named by SHA range in
  the PR body.
- [ ] **Markers (V1, L1).** `test/git-data-markers.test.ts` passes: path shape, non-absolute root throws, root under a
  `workspaceTenantDenyRoots()` entry, orphan sweep skips it, `reapWorkspace` removes it; account erasure removes the
  user's markers in every workspace including the `workspace_has_members` retained branch; `removeWorkspaceMember`
  removes them; a failed delete does not stop erasure and reports only the 8-hex hash prefix.
- [ ] **Classifier (V6; Guard 1).** `test/git-data-availability.test.ts` covers each `via` and reason, line anchoring,
  excluded classes, and a forged packed-refs line classifying `null`; the census reads both real scripts.
  `test/git-data-availability-real-git.test.ts` classifies real wrapper rejects, a real provision refusal and a real
  ssh connect failure, hermetic per Sharp Edges.
- [ ] **Paging (V4, V10; Guard 2).** Exactly one emit per marker write and per rescue (unit test); pin faults emit
  nothing; emit on the message path with `user_id_hash` from `hashUserIdForSentryTag`, never a raw id, stderr or
  `err.message`. `test/sentry-git-data-unavailable-alert-op-contract.test.ts` passes with IMPORTED constants;
  `bash scripts/sentry-alert-reference-gate.sh` passes. `hash-user-id.ts --sentry-tag` and
  `sentry-issue.sh --tag-values` have passing tests.
- [ ] **Delivery (V7).** `test/workspace-storage-notice-dispatch.test.ts` passes: frame only after `session_started` or
  `session_resumed` for that conversation (new-conversation ordering); current state including `null` on every start
  and reattach; live `backup_failed` only with an open socket; `null` when a marker clears; flag off writes and sends
  nothing; census allowlist exactly `server/cc-dispatcher.ts` and `server/agent-runner.ts`.
- [ ] **Agent directive (U4, V5).** Section-scoped assertions: the per-variant directive is present while the marker
  holds and absent otherwise, in both runners; gutting the directive body turns the test RED.
- [ ] **Client.** `test/chat-surface-workspace-storage-notice.test.tsx` passes: exact strings and the banned-word list
  pinned inside the test file; `role="status"`, no `role="alert"`; `streamState` and the working indicator unchanged
  by a mid-stream notice; mismatched `conversationId` renders nothing; one slot per conversation; `null` removes; no
  horizontal overflow at 375px; the reconnect strip says only "Continuing…" while `stale_workspace` shows (CPO C9).
  `test/ws-zod-schemas.test.ts` and `test/chat-message-exhaustiveness.test-d.ts` cover the variant; an unknown frame
  type is still dropped.
- [ ] **Copy fidelity.** `chat-copy.ts` strings equal the approved copy in `## Domain Review` byte for byte; the
  template equals the approved template text with the scope-guard header (CPO C6), the planned-maintenance variant
  (CPO C5) and the in-chat recovery line in 3a (CPO C8, V5).
- [ ] **Docs.** New ADR created via `soleur:architecture create`; ADR-025 Related line; `git-data-luks-cutover-5274.md`
  links the template, corrects "## What users see", carries the outage flow and the redeploy hold;
  `alpha-tester-onboarding.md` links the template; the Art. 30 register's git-data replication entry is confirmed to
  cover the marker identifier or the three policy documents are updated together (L1).
- [ ] **Types and C4.** `npx next typegen && npx tsc --noEmit` clean in `apps/web-platform`;
  `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] **Issue hygiene.** Comments on #11716 and #13890; one follow-up issue for the card on surfaces without a chat
  socket. PR body uses `Closes #13891` only.
- [ ] **Review.** `soleur:engineering:review:user-impact-reviewer` runs and names the overwrite-on-recovery path.

### Post-merge (operator)

- [ ] **The rule is live (CPO C3).** After `apply-sentry-infra.yml` runs on main, `scripts/sentry-alert-live-fidelity.sh`
  reports `git_data_unavailable` matching both ops with the email route.
- [ ] **The rule delivers (forced event).** Live fidelity compares configuration only; it never fires an event or reads
  `lastTriggered`. Run the runbook procedure "Proving delivery with a forced event" for this rule, agent-run, no SSH:
  (1) send ONE synthetic event through the Sentry ingest with `feature=git-data-availability`,
  `op=git-data-unavailable` and its own message (for example `SYNTHETIC delivery test for #13891, safe to resolve`),
  the project DSN read from Doppler `soleur/prd` into a shell variable and never echoed; (2) read `lastTriggered` for
  `git-data-unavailable` through the Sentry README's "Read the live route" call and confirm it advanced past step 1;
  (3) record the named recipient who received the email (an unchanged mailbox with an advanced `lastTriggered` means
  the route delivers to nobody: stop); (4) RESOLVE the synthetic issue (never archive it) and record the
  `lastTriggered` time, the recipient and the issue link on #13891.
- [ ] **B-3 in prd before B-2's prd window** (U1, S1): `/health` reports the merge commit's build before #13890's window
  opens.
- [ ] **Planned-maintenance notice (CPO C5)** sent from the template before B-2's prd window: tracked on #13890.

## Domain Review

**Domains relevant:** Product, Engineering, Marketing, Support, Legal (via the template scope guard)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Two batched rulings on 2026-12-11 (T1–T6, then U1–U6), recorded verbatim in
`knowledge-base/project/specs/feat-one-shot-keyward-b3-git-data-unavailable-13891/decision-challenges.md`. The second
batch made the plan fail-closed on data: the overlay-failed overwrite path is fixed in B-3 (U1), the notice is keyed to
per-worktree evidence (U2), delivery follows the approval-card precedent (U3), the agent is told (U4), non-chat surfaces
get a follow-up issue (U5), and the emit uses the message path with `user_id_hash` (U6). A third batch (V1-V10, after
the seven-reviewer plan-review panel) made the pre-push check unconditional, moved markers to a host-only per-user
path, made every marker write page, cut the process record and the `store_unavailable` variant, and moved the notice
to a new ADR.

### Marketing (CMO)

**Status:** reviewed
**Assessment:** No announcement; quiet week for the community digest; not tweet-eligible on its own. Copy risks R1–R11
(speak as "we", no role names, lead with the certain fact, "You can keep working", a jargon-ban test, the
`QUIET_WINDOW_MESSAGE` anti-precedent, no emoji, an all-clear that never claims "no data lost", "Next update by", fixed
`{{what_to_do}}` options) were handed to the copywriter and all are met. Recommended `soleur:marketing:copywriter` by
name; invoked.

### Support (CCO)

**Status:** reviewed
**Assessment:** Template structure (pre-notice, initial, update, all-clear confirmed and unconfirmed), send trigger (the
new Sentry rule; send within about 30 minutes to exposed testers only, identified by `user_id_hash`), all-clear after
storage answers for about 15 minutes, a say/never-say table, fixed pick-lists for the `{{…}}` fields, links from the onboarding
Slack section and the runbook's reopen-failed step, the stale runbook "## What users see" corrected, a redeploy hold.
Log the send as `outage_notice_at`, never `nudged_at`; whether it counts toward #1442 is the CPO's call (not this PR).
All folded into Files to Create/Edit.

### Legal (CLO; CPO C6)

**Status:** reviewed
**Assessment:** The template header routes any suspected data loss or exposure away from this template to an incident
(PIR) and the CLO for GDPR Art. 33/34 timing. The gdpr-gate plan audit found no regulated-data path in the file lists
(0 of 30 planned paths match the canonical regex); the only new personal-data-adjacent field is `user_id_hash`, a
peppered HMAC already used for Sentry tags. The CLO ruled (L1) that the per-user marker filename is pseudonymous
personal data: account erasure and member removal must both delete it, and the Art. 30 register's git-data entry must
cover it.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead, soleur:marketing:copywriter
**Skipped specialists:** none
**Pencil available:** yes

**Brainstorm-recommended specialists:** none (no brainstorm; the CMO's copywriter recommendation was honoured).

#### Findings

- **CPO final review (plan-review panel): C1–C7 met; added C8 (in-chat recovery of rescued work before the 3a
  all-clear), C9 (no "workspace restored" wording while `stale_workspace` shows) and C10 (the card never ships without
  the pre-push check).** Roadmap note: #13890 and #13891 gate a scheduled prd window but sit in "Post-MVP / Later".
- **CPO plan-time sign-off: approved with conditions C1–C7** (decision-challenges row CPO-C1..C7). C1 is met in this
  plan by the U1 pre-push check; C2 and C4 by the copy and its tests; C3 by the post-merge live-rule AC; C5 and C6 by
  the template; C7 by the wireframes.
- **spec-flow-analyzer:** 9 flows, 24 gaps. The two critical gaps (G1 overwrite on recovery, G2 session-end notice
  reaching almost nobody) and G3 (a false "may not be loaded" for users whose worktree was on disk) changed the design:
  per-worktree markers, three evidence-keyed variants, re-send on session start. G4–G9, G11, G16, G17, G20, G21 are
  covered by U3/U4/U5 and the test list; G10/G15 (no in-app all-clear) accepted for alpha (decision X1); G12 deferred to
  a follow-up issue; G18 accepted residual (CTO T3 dissent); G22 is the template pre-notice. G13: the template's
  default `{{what_to_do}}` (W1) matches the `stale_workspace` card and the template never assumes an in-app card was
  seen. G14: recipients by `user_id_hash` (V10 tooling), send trigger the page, all-clear trigger storage answering for
  about 15 minutes plus one successful push. G19: Guard 2 in CI plus the post-merge live-rule AC (CPO C3). G20: `.pen`
  frame 5 and a 375px RTL width assertion (no horizontal overflow). G21: `role="status"`, no colour-only meaning,
  `data-message-type`. G24: the notice re-fires whenever evidence reappears (re-send on session start).
  Re-validation (spec-flow, plan-review) added N1–N5, ruled in V1–V10.
- **Wireframes:** wireframes ready for async review at
  `knowledge-base/product/design/chat/screenshots/` (`git-data-unavailable-notice-*.png`), source
  `knowledge-base/product/design/chat/git-data-unavailable-notice.pen`. Frames: stale_workspace at session start;
  backup_failed arriving mid-stream with the working indicator still visible; store_unavailable in a resumed
  conversation; side by side with the reconnect "workspace restored" notice; mobile 375px. Frames 3 and 4 are partly
  superseded by V7/V8 and CPO C9: the `store_unavailable` variant is cut, and the reconnect strip shows only
  "Continuing…" while `stale_workspace` shows. Frames 1, 2 and 5 stand; the implementer follows the plan where they
  differ.

#### Approved copy (copywriter, 2026-12-11; implement verbatim, ASCII apostrophes)

| Variant | Title | Body |
|---|---|---|
| `stale_workspace` | `Latest version not loaded` | `We couldn't load the latest saved version of this project, so recent changes may be missing here. If so, wait for us before redoing them; we won't overwrite newer saved work. We've been alerted.` |
| `backup_failed` | `Not backed up yet` | `Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.` |

- No "Platform notice:" prefix: this is its own lifecycle card like `context_reset`; the prefix would read as an error
  banner (decision X2 closed). `BASH_UNAVAILABLE_NOTICE` actually lives in `server/sandbox-startup-classifier.ts`.
- "we won't overwrite newer saved work" is true only because U1 ships in the same PR; the copy and the check must not
  be split.
- **Banned-word test** (case-insensitive, word-start anchored, over title + body). All variants: `git, keyward, luks,
  encrypt, volume, store, replica, push, sync, graft, overlay, worktree, host, server, safe, nothing was lost, data
  loss, breach, locked, automatically, operator, cto, admin, your, error, fail, lost, corrupt, platform notice`.
  `stale_workspace` also: `yet, until, soon, restor, come back, once`. Every body ends with `We've been alerted.`,
  contains `this project`, and is ASCII only.
- **Tester template** text (header scope guard, `{{…}}` fields, pick-lists M/W/S, variants 0, 1, 2, 3a, 3b, say/never-say
  table) is the copywriter's deliverable, persisted at
  `knowledge-base/project/specs/feat-one-shot-keyward-b3-git-data-unavailable-13891/approved-copy.md` and copied verbatim into
  `knowledge-base/support/templates/git-data-unavailable-tester-message.md` at work time. Its default `{{what_to_do}}`
  (W1) matches the `stale_workspace` card.
- **Wireframe concerns (ux-design-lead):** the live reconnect "workspace restored" banner (green, top of chat) above
  a `stale_workspace` card reads as a contradiction in words (decision X3: keep both for this PR, CPO to look at
  review); the mid-stream arrival in frame 2 happens when another leader's session end or a reattach re-send lands
  during a reply; the mobile `stale_workspace` body wraps to 6 lines at 375px, readable, grey body text at about 5.3:1
  contrast (AA).
- Open copy notes, accepted for alpha: "wait for us" has no in-app "done" signal (the Slack all-clear closes it); the
  `stale_workspace` card omits the weaker "changes made now may not be backed up" fact to stay within two sentences.

## Test Scenarios

| # | Given | When | Then |
|---|---|---|---|
| 1 | Store volume not mounted; fresh graft | first message | overlay marker written; one event `reason=store_offline, phase=session_start`; after `session_started`, `stale_workspace` card; directive present |
| 2 | Scenario 1, store back, user edits, session ends | `replicateToGitData` | check finds the store tip not an ancestor, rescues it as `soleur-store-tip-<sha12>`, emits `git-data-store-tip-rescued`; step 1 pushes the rescue head, then main; backup marker absent; overlay marker kept (a rescue happened) |
| 3 | Scenario 2, next session | user asks to bring back earlier work | the agent shows the difference against the rescue branch and merges only after the user agrees |
| 4 | Store down at session end, socket open | session ends | backup marker written, one event, live `backup_failed` card |
| 5 | Store down at session end, tab closed | user returns on the same host | `backup_failed` card after `session_started` until a push succeeds; then `null` removes it |
| 6 | No marker anywhere, store tip newer (rebased elsewhere, pre-deploy worktree) | session end | check still runs and rescues; no main push over the newer tip |
| 7 | Notice arrives while a reply streams | frame lands | card appears; `streamState` and the working indicator unchanged |
| 8 | Two tabs on different conversations | frame for A | renders only in A |
| 9 | Team member B in owner A's workspace | B's backup fails | only B's marker and card; A sees nothing |
| 10 | Reconnect while `stale_workspace` shows | reattach | strip says only "Continuing…"; card re-sent |
| 11 | `GIT_DATA_STORE_ENABLED` unset | any failure | no marker, no card, no event |
| 12 | Pin fault on the push | failure | backup marker written, no new event (pin-fault rule pages) |
| 13 | Forged packed-refs line in stderr | classify | `null`; the event still fires with `reason=other` because a marker was written |
| 14 | A script gains a new `reject` | CI | Guard 1 census RED |
| 15 | User account erased while a teammate keeps the workspace | erasure | the user's markers removed in that workspace |
| 16 | Old client during a rolling deploy | new frame | dropped at the zod boundary, no throw |

## Dependencies & Risks

- **Ordering.** B-3 must be in prd before B-2's prd window (#13890). Independent of B-1b.
- **Risk: the pre-push check is the first app-side write-path change since go-live.** Mitigated by real-git tests on a
  `file://` store and by being additive (it only adds rescue heads and can only skip a push that would otherwise lose
  data). It touches no hash-bound host file, so the #11716 deferral reason does not apply.
- **Risk: copy drift.** Mitigated by exact-string tests that import `chat-copy.ts` and a banned-word test.
- **Risk: false "We've been alerted".** Every marker write pages (V4); Guard 2 in CI; post-merge live-fidelity AC (CPO C3).
- **Residual (accepted).** A store that hangs after connecting, and a kill or timeout with no connect phrase, stay
  untagged (`reason=other`; they still page because a marker is written). A harmless local rebase makes a rescue
  branch and a page (V2 dissent). A user whose tree is on disk learns of an outage at session end (V8 dissent).
  Non-chat surfaces get data safety and the directive but no visible card (follow-up issue). #11716's host-side fence
  stays open for pushes that bypass `replicateToGitData`.

## Success Metrics

- During B-2's prd window, every tester who opens a session sees the right card, and no store tip from before the
  window is lost (operator check: `scripts/sentry-issue.sh --tag-values <issue> user_id_hash` matched with
  `hash-user-id.ts --sentry-tag`; a `git-data-store-tip-rescued` event wherever a tip diverged).
- The first event of an outage pages at once (empty trigger group), and the rule sends at most one email per op issue
  per 3 h (`frequency_minutes = 180`). Other users hit inside that window do not page, so every page is followed by a
  read of the issue's `user_id_hash` tag values.
- Zero tester messages asking "where did my work go" during the window.

## Sharp Edges

- Write the overlay marker BEFORE `fetchFromGitData`, not in the `catch`: a process killed mid-fetch must leave it.
- The ancestry check runs `--is-ancestor <storeTip> <localHead>`, in that order; the reverse order misses a store tip
  strictly ahead of HEAD (Guard 3 mutation 1).
- Treat exit 128 from `merge-base` (shallow clone, missing object) as "not an ancestor": rescue, never skip.
- The check runs on every call; never gate it on a marker (Guard 3 mutation 3). Never use `fetchFromGitData` for it.
- Markers live under `<WORKTREE_ROOT>/.soleur-markers/`, never inside the workspace or `.git` (agent-writable).
- Send the notice only after `session_started`/`session_resumed` has gone out, or the client drops it.
- `context_reset` has no conversation filter on the client; do not copy that arm. Copy `approval_request`'s.
- Do not add the frame to `BUFFERED_FRAME_TYPE_MAP` or the `stream_event` fall-through group.
- The Error path of `reportSilentFallback` loses tags to the pino mirror (#8629); the emit must be the message path.
- Use `hashUserIdForSentryTag`, not `hashUserId`, for the Sentry tag.
- Phrase constants are the only matcher inputs; match only on line-anchored prefixes; no `message` fallback.
- The 3b all-clear asks testers to "end one session the usual way": at work time confirm a cc-runner tab close
  (`handleCcCloseQuery`, reason `disconnected`) runs `replicateAndReleaseCcWorktreeLease`, and if not, name the
  control in the template. Same host only: markers and unbacked-up changes are host-local.
- Never commit a filled-in template; testers' names and channels stay out of the repo.
- **Tests are hermetic on the shared host (CTO devex).** Copy tests pin literal strings and the banned-word list inside
  the test file and import `chat-copy.ts`; no test reads `knowledge-base/project/**` (archived at ship). ssh runs with
  `-F /dev/null -o BatchMode=yes -o ConnectTimeout=2` against a port bound then released, never a fixed port; git runs
  with `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1` in an `mkdtemp` dir removed in `afterAll`.
- **Directive tests read the directive's own section**, matched by its heading: `BASH_UNAVAILABLE_PROMPT_DIRECTIVE`
  already contains "temporarily unavailable on our side", so a whole-prompt `toContain` passes with the new directive
  emptied (SE6). A mutation that guts the directive body must go RED.
- **Roadmap hygiene (CPO).** #13890 and #13891 sit in "Post-MVP / Later" but gate a scheduled prd window; move them to
  the current phase or note it on the roadmap at ship.

### Research Insights (deepen-plan, 2026-12-11)

- **Real-git fixtures** (learnings `2026-11-09-merge-base-paired-against-merge-result-recounted-base-arc.md`,
  `test-failures/2026-11-11-the-fake-transport-raced-the-push-and-the-guard-rows-sampled-one-push.md`): include a
  fixture whose merge-base sits behind local HEAD and a shallow fixture where `merge-base` exits 128; the fake
  transport holds the pipe open as ssh does, and guard rows assert on every push in a sequence, not only the first.
- **Op list completeness** (learning `2026-06-03-sentry-alert-match-feature-only-when-feature-is-dedicated.md`): the
  rule's `op in` lists every op the paging function can send; the op-contract test asserts the list equals the emitted
  set, and a census counts `reportGitDataUnavailable(` call sites against marker-write sites (Guard 2 mutation 5).
- **Check-then-act window** (learning `2026-11-18-a-revocation-fix-closed-the-window-i-named-not-the-windows-between-grant-read-and-register.md`):
  run the check after the last await that can move local refs, immediately before step 1; the per-worktree lease plus
  the in-process chain mean no other writer moves the user's namespace between the check and the push. A test moves a
  local ref between check and push and expects the check to see it.
- **Runbook verification** (learning `2026-09-27-the-recovery-procedure-i-wrote-to-stop-a-double-fire-could-cause-one.md`):
  each runbook step names the exact op and tag it checks; none relies on a signal a recovery step itself re-fires.
- **Code facts confirmed** (implementation-realism pass): `reapWorkspace` (`server/workspace.ts`) and
  `createRescueBranch`/`preserveStoreTip` are module-private today (the move to `git-data-rescue.ts` exports them);
  `replicateAndReleaseCcWorktreeLease` uses a bare `catch {` that must bind `err`; `WORKTREE_ROOT` is read from
  `process.env.WORKTREE_ROOT` (default `/var/lib/soleur/worktrees`); `frequency_minutes = 180` is unused in
  `issue-alerts.tf`; the client's `approval_request` arm filters by `realConversationIdRef` and `context_reset` does not.
