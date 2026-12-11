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
| ADR-025 names `test/ws-known-types-guard.test.ts` as the coverage guard | That file was deleted (`59f826c577`). Coverage now lives in `test/ws-zod-schemas.test.ts` (`_SchemaCovers`) and `test/chat-message-exhaustiveness.test-d.ts` | Extend the two live tests. Correct the stale pointer in the ADR-025 one-line edit |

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

One classifier, two per-worktree markers, one process record, one fail-closed pre-push check, one notice with three
variants, one agent directive, one page, one template. All of it lands in this PR.

1. **Classifier** (`server/git-data-availability.ts`, new). `classifyGitDataUnavailable(err)` returns
   `store_offline | store_frozen | host_unreachable | null`. It follows the `isFirstSessionStoreMiss` contract: exit
   code 128, then a phrase on a string `stderr`, falling back to `message`. Excluded classes are checked FIRST by type:
   `GitDataAuthorizationError`, `GitDataUrlRewriteError`, `HostGitRefusedError`, a pin fault
   (`classifyGitDataPinFault(err, via) !== null`), and the first-session miss. The phrases are module constants, and
   a test greps `infra/git-data-transport-wrapper.sh` for each one.

   | Reason | Phrase(s) | Source |
   |---|---|---|
   | `store_offline` | `git-data store is not mounted at`, `is not served by`, `store not verified:`, `cannot verify the store` | wrapper `reject` calls in the mount and mapper section |
   | `store_frozen` | `store is frozen for cutover` | wrapper cutover-freeze `reject` |
   | `host_unreachable` | `ssh: connect to host` together with `Connection timed out`, `Connection refused` or `No route to host` | OpenSSH client; dial bounded by `ConnectTimeout=8` (`server/git-auth.ts` `GIT_DATA_SSH_BOUND_OPTS`) |

2. **Per-worktree markers** (CTO U1, U2). Two empty files inside the worktree's git dir, resolved with
   `git rev-parse --absolute-git-dir`, so workspace erasure and reap remove them with the worktree (a test proves it):
   - `soleur-overlay-pending`: written on a fresh graft BEFORE `fetchFromGitData`, cleared only on a clean overlay
     outcome (adopted, already at the tip, rescue created, ref absent, first-session miss). Any other failure,
     classified or not, and a crash between the write and the fetch, leave it in place.
   - `soleur-backup-pending`: written on any `replicateToGitData` outcome other than success (failed, shed, refused by
     the pre-push check), except `GitDataAuthorizationError` and the store-disabled no-op. Cleared only when the step-2
     push succeeds.

3. **Fail-closed pre-push check** (CTO U1) inside `replicateToGitData` (`server/git-data-replication.ts`), after
   authorization and slot acquisition and before the step-1 rescue listing, so every caller (cc runner, legacy
   runner, scheduled runs) is covered. When `soleur-overlay-pending` is present:
   - fetch the store refs; for every `refs/remotes/git-data/<b>` that has a local `refs/heads/<b>`, run
     `git merge-base --is-ancestor <storeTip> <localHead>`. Exit 0 means fast-forward or equal. Any other exit,
     including 128 on a shallow or missing object, creates the local `soleur-store-tip-<sha12>` rescue branch (reusing
     `createRescueBranch` from `ensure-workspace-repo.ts`). Never reset at session end;
   - if the fetch or a rescue fails, return a distinct non-ok outcome (`overlay_check_failed`), skip the main push and
     keep the marker (which also writes `soleur-backup-pending`);
   - when the check passes, clear the marker. Step 1 already pushes rescue heads before `main` and throws before
     `main` if that push fails.
   The gate direction matters: "store tip does not descend from HEAD" alone misses a store tip strictly AHEAD of HEAD,
   which the force-push would silently rewind.

4. **Process record** (CTO T1, unchanged). A module-level `{ reason, observedAt, spellId } | null`, process-global by
   design, holding no per-user data. `observeGitDataFailure({ err, phase, userId })` classifies; on a hit it sets the
   record (a new `spellId` only when none is live), emits the paging event (step 6) and returns the reason.
   `observeGitDataSuccess()` clears it. `currentGitDataUnavailability(now)` returns it inside the 10-minute TTL. The
   record and the markers are independent: expiry clears no marker, a marker clearing leaves the record.

5. **Notice variants and delivery** (CTO U2, U3). `resolveStorageNoticeVariant({ worktreeGitDir, now })` reads the two
   markers and the record (local files only, no network) and returns the strongest of
   `stale_workspace` (overlay marker) > `backup_failed` (backup marker) > `store_unavailable` (record only) > `null`.
   - **Session start or reattach.** After `ensureWorkspaceRepoCloned` resolves in `server/cc-dispatcher.ts` and
     `server/agent-runner.ts`, and on reattach, send `{type:"workspace_storage_notice", variant, conversationId}`
     through `sendToClient` while a variant holds. Dedupe key: (socket session, conversationId, variant), so a reload
     or a new tab gets it again while the evidence holds.
   - **Session end, live.** After a failed `replicateToGitData`, send the `backup_failed` notice if the socket is open;
     dedupe per (conversationId, spellId) so the legacy runner's N leaders produce one. If the socket is closing, the
     backup marker carries the notice to the next session start instead.
   - Not buffered, no `seq`, not in `BUFFERED_FRAME_TYPE_MAP`.
   - `replicateToGitData` keeps throwing and keeps its own `git_data_replication_push` report.

6. **Paging** (CTO T4, U6).
   - **The emit.** `observeGitDataFailure` reports on the MESSAGE path: `reportSilentFallback(null, …)` inside
     `Sentry.withIsolationScope` with `scope.clearBreadcrumbs()`, mirroring `reportGitDataPinFault`
     (`server/git-data-pin-fault.ts`, "MESSAGE PATH ON PURPOSE"). The Error path loses tags to the pino mirror (#8629).
   - **The event.** `feature: "git-data-availability"`, `op: "git-data-unavailable"`, tags
     `{ reason, phase, user_id_hash }` where `user_id_hash = hashUserIdForSentryTag(userId)` (`server/observability.ts`),
     so the operator can list exposed testers with `scripts/sentry-issue.sh`. Never a raw id, stderr or `err.message`.
     One event per (user, phase, spell); throttling lives in the rule.
   - **The rule.** `sentry_alert.git_data_unavailable` in `infra/sentry/issue-alerts.tf` matches
     `tagged_event op eq git-data-unavailable`, `frequency_minutes = 30`, email to issue_owners then ActiveMembers,
     the same route as `git_data_boot_fatal`, shaped like `git_data_host_key_pin_fault`. Its description links the
     tester template.
   - **The paperwork.** `alert-reference.json` regenerated with `REGEN_CMD`, a README rule-list line, a new
     op-contract test.

7. **Wire frame** (CTO T2, U3), a new ADR-025 lifecycle notice.
   - **Shape.** `lib/types.ts` adds `WORKSPACE_STORAGE_NOTICE_VARIANTS = ["stale_workspace", "backup_failed",
     "store_unavailable"] as const` and the `WSMessage` variant `{ type: "workspace_storage_notice"; variant;
     conversationId }`. The reason never leaves the server.
   - **Mirrors.** The zod literal in `lib/ws-zod-schemas.ts`; the server-only outbound exhaustiveness list in
     `server/ws-handler.ts`.
   - **Client.** `lib/ws-client.ts` gets its own `case "workspace_storage_notice"` (not the `stream_event`
     fall-through, no reattach-promotion side effect) that drops a frame whose `conversationId` differs from
     `realConversationIdRef.current`, like `approval_request`. It never dispatches `clear_streams`.
     `lib/chat-state-machine.ts` gains a `ChatMessage` variant whose reducer replaces per (conversationId, variant) and
     never touches `streamState`.
   - **Render.** `components/chat/chat-surface.tsx` renders a quiet status card (`role="status"`,
     `aria-live="polite"`, meaning not carried by colour alone, `data-message-type="workspace_storage_notice"`, wraps at
     375px). Copy lives in `components/chat/chat-copy.ts` as `WORKSPACE_STORAGE_NOTICE_COPY:
     Record<WorkspaceStorageNoticeVariant, {title, body}>`.
   - **Unchanged.** `WSErrorCode`.

8. **Agent directive** (CTO U4). One fixed constant per variant in `server/cc-dispatcher.ts`, appended to the system
   prompt on every prompt built while the variant holds, exactly as `BASH_UNAVAILABLE_PROMPT_DIRECTIVE` is. No reason,
   id or dynamic text. It tells the agent not to say work is saved or backed up; for `stale_workspace`, that recently
   saved files may be missing and must not be recreated or restored without asking; and to describe the cause only as
   "temporarily unavailable on our side". The legacy runner's prompt builder gets the same append.

9. **Copy.** The copywriter's approved text is fixed in `## Domain Review` and the `.pen`, implemented verbatim from
   `chat-copy.ts`; tests import the const, pin each string and assert a banned-word list never appears (CPO C4).

10. **Tester template** (CTO T5, CPO C5, C6). `knowledge-base/support/templates/git-data-unavailable-tester-message.md`:
    a scope-guard header, a planned-maintenance pre-notice, an initial notice, an update, and two all-clears
    (confirmed, unconfirmed). Template fields (`{{…}}`) only, no tester data, wording consistent with the cards.

11. **Docs.** ADR-025 one-line Decision edit (second variant; live guard tests). Runbook
    `git-data-luks-cutover-5274.md`: link the template from § "The boot reopen failed", correct the stale
    "## What users see", and add "hold web redeploys while storage is down" (CTO U5). `alpha-tester-onboarding.md`
    § "Slack channel": link the template. Comment on #11716 (the overlay-failed slice is covered) and on #13890 (B-3 in
    prd before B-2's prd window). File one follow-up issue for the notice on surfaces without a chat socket (Today and
    scheduled runs, KB browser, support SSE persona) with re-evaluation criteria (CTO U5).

## Technical Considerations

- **Inert by default.** Nothing fires, and no marker is written, unless `GIT_DATA_STORE_ENABLED=true`. There is no
  runtime flag (CTO T6), so it is live for B-2's prd window as soon as it is deployed.
- **Fail-closed where data is at stake, fail-soft elsewhere.** The pre-push check can skip a session-end push; that
  push would have failed anyway while the store is down, and after recovery the check rescues the store tip first. No
  user-visible path is blocked.
- **No new autonomous surface.** No probe, timer or daemon.
- **Per-process record.** Holds a reason enum, a timestamp and a spell id, no per-request data (the
  `soleur:nextjs-react` rule). Each web host keeps its own (accepted dissent, CTO T1); the markers are what make the
  user-specific variants correct across sessions.
- **Progress contract** (`soleur:ai-elements`). The card is an inline status message. It never clears or hides the
  working indicator, asserted by a mid-stream test.
- **Rolling deploy.** An old client drops the unknown frame type at the zod boundary; confirmed in
  `test/ws-zod-schemas.test.ts`.
- **Two dispatch paths.** A census test asserts every `replicateToGitData` call site and every
  `ensureWorkspaceRepoCloned` dispatch site references the availability module
  (`hr-write-boundary-sentinel-sweep-all-write-sites`).
- **Delegated and team sessions.** The notice goes to the chatting userId (`sendToClient` scope); copy says "this
  project". Markers are per worktree, so the owner sees a member's `backup_failed` only in that worktree.
- **NFR.** Session start adds two `stat` calls and a record read. The pre-push check adds one fetch, only while the
  overlay marker is set.

## Files to Create

- `apps/web-platform/server/git-data-availability.ts` — classifier, markers, record, variant resolver, paging emit.
- `apps/web-platform/test/git-data-availability.test.ts` — classifier table (every reason, every excluded class, the
  `message` fallback); wrapper phrase parity; record TTL, spell and clear; marker write and clear rules; variant
  precedence; message-path emit with `user_id_hash` surviving.
- `apps/web-platform/test/git-data-availability-real-git.test.ts` — positive control: real `git fetch`/`push` against a
  stub transport printing each real wrapper reject, and real ssh against a closed local port.
- `apps/web-platform/test/git-data-replication-overlay-check.test.ts` — real git against a `file://` store: store tip
  strictly ahead, diverged, fast-forward; marker plus failed fetch means no main push and `soleur-backup-pending`
  written; a crash after the marker write keeps it; the earlier store tip stays referenced after recovery (G1 AC).
- `apps/web-platform/test/workspace-storage-notice-dispatch.test.ts` — session start sends the right variant; a
  re-sent notice after reconnect; the live session-end notice only with an open socket, one per spell across 3 leaders
  × 2 turns; a closed socket at session end then a new session start shows `backup_failed`; flag off writes and sends
  nothing; success sends nothing and clears; excluded classes send nothing; the agent directive is present per
  variant; erasure and reap leave no marker; census.
- `apps/web-platform/test/chat-surface-workspace-storage-notice.test.tsx` — modelled on
  `chat-surface-context-reset.test.tsx`: exact strings imported from `chat-copy.ts`; banned words absent; `role="status"`
  and no `role="alert"`; `streamState` and the working indicator unchanged by a mid-stream notice; a mismatched
  `conversationId` renders nothing; a brand-new conversation renders it once the id is known; no duplicates.
- `apps/web-platform/test/sentry-git-data-unavailable-alert-op-contract.test.ts` — emitter `feature`, `op` and tag
  keys IMPORTED and equal to the rule filter; frequency, route and `alert-reference.json` entry.
- `knowledge-base/support/templates/git-data-unavailable-tester-message.md` — the tester Slack template.
- `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` and
  `knowledge-base/product/design/chat/screenshots/git-data-unavailable-notice-*.png` — produced and committed in plan
  Phase 2.5 by `soleur:product:design:ux-design-lead`.

## Files to Edit

- `apps/web-platform/server/git-data-replication.ts` — the pre-push overlay check, the `overlay_check_failed` outcome,
  and the backup marker write and clear.
- `apps/web-platform/server/ensure-workspace-repo.ts` — overlay marker write before the fetch and clear on clean
  outcomes; observe helpers in the success path and the `catch`. Return value and existing reports unchanged.
- `apps/web-platform/server/cc-dispatcher.ts` — session-start and reattach notice; `replicateAndReleaseCcWorktreeLease`
  success, failure and live session-end notice; the variant directive append.
- `apps/web-platform/server/agent-runner.ts` — the same sites and the directive on the legacy runner.
- `apps/web-platform/server/ws-handler.ts` — `workspace_storage_notice` in the server-only outbound exhaustiveness list.
- `apps/web-platform/lib/types.ts` — the variant tuple and the `WSMessage` variant.
- `apps/web-platform/lib/ws-zod-schemas.ts` — the zod variant (`_SchemaCovers`).
- `apps/web-platform/lib/ws-client.ts` — `case "workspace_storage_notice"` with the conversation filter.
- `apps/web-platform/lib/chat-state-machine.ts` — `ChatMessage` variant and an idempotent replace action.
- `apps/web-platform/components/chat/chat-surface.tsx` — the inline status-card branch.
- `apps/web-platform/components/chat/chat-copy.ts` — `WORKSPACE_STORAGE_NOTICE_COPY`.
- `apps/web-platform/test/ws-zod-schemas.test.ts`, `apps/web-platform/test/chat-message-exhaustiveness.test-d.ts` —
  coverage for the new variant.
- `apps/web-platform/infra/sentry/issue-alerts.tf` — `sentry_alert.git_data_unavailable`.
- `apps/web-platform/infra/sentry/alert-reference.json` — the regenerated entry.
- `apps/web-platform/infra/sentry/README.md` — a rule-list line.
- `knowledge-base/engineering/architecture/decisions/ADR-025-ws-lifecycle-notice-event-family.md` — the one-line
  Decision edit.
- `knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md` — template link from § "Slack channel".
- `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md` — template link, corrected
  "## What users see", redeploy hold.

Any other consumer the union-widening sweep finds is added at work time. Run the three patterns over `lib/`,
`components/`, `server/`, `e2e/` and `test/` (`cq-union-widening-grep-three-patterns`): `"workspace_storage_notice"`,
`WSMessage["type"]` switches, and `msg.type ===` chains. Run `tsc --noEmit` too.

## Implementation Phases

0. **Before any UI code: load `soleur:ai-elements` and `soleur:nextjs-react`.** Read the committed `.pen` screenshots.
1. **Data safety first (TDD).** Write `git-data-replication-overlay-check.test.ts` RED, then the markers and the
   pre-push check (GREEN). This is the CPO C1 condition; nothing else ships without it.
2. **Classifier, record, variants (TDD).** `git-data-availability.test.ts` and the real-git control RED, then the
   module.
3. **Paging.** Op-contract test RED, then the rule, `alert-reference.json` and the README line.
4. **Wire frame and client.** zod, exhaustiveness and RTL tests RED, then types, zod, ws-client, state machine,
   surface and copy.
5. **Server wiring and directive.** Dispatch tests RED (census included), then `ensure-workspace-repo.ts`,
   `cc-dispatcher.ts`, `agent-runner.ts`, `ws-handler.ts`.
6. **Support and docs.** Template, runbook edits, ADR-025 line, the #11716 and #13890 comments, the follow-up issue.
7. **Verify.** In `apps/web-platform`: `npx next typegen && npx tsc --noEmit`; the targeted vitest files above plus
   `test/ws-protocol.test.ts`, `test/chat-surface-context-reset.test.tsx` and the existing
   `test/git-data-replication*.test.ts`; from the repo root `bash plugins/soleur/test/c4-count-parity.test.sh`. Do not
   run the full battery on the shared host.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - An `error`-shaped notice that ends the reply they are reading mid-turn.
  - A notice that says their work is safe when the session's changes exist only on one web host's disk. A redeploy then discards them, and the user was told not to worry.
  - A notice on every git hiccup (a false outage) that trains the tester to ignore it.
  - Silence: the classifier misses the real wrapper phrase, and the user again opens a stale workspace with no explanation.
  - **Their newer saved work silently overwritten when storage returns** (CPO C1): a session that started on a stale clone force-pushes over the store tip, which the host's gc then prunes. The pre-push overlay check (Proposed Solution step 3) is the guard; `soleur:engineering:review:user-impact-reviewer` must name this path at review.
  - A notice in the wrong conversation, or one that never reaches a user whose socket closed at session end.
  - An agent that tells the user "your work is saved" while the card says the opposite.
- **If this leaks, the user's data is exposed via:**
  - The new Sentry event or log line, if it carried a raw user id, workspace id, repository path or git stderr. The design emits only a reason enum, a phase and `user_id_hash` (`hashUserIdForSentryTag`, a peppered HMAC), on the message path inside a forked isolation scope with breadcrumbs cleared.
  - The tester template, if a filled-in copy with a tester's name were committed. The template has template fields (`{{…}}`) only, and `alpha-tester-onboarding.md` already forbids committing tester identifiers.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** this increment inherits the parent plan's threshold. With two alpha testers, one tester told "your work is safe" who then loses a session's changes is a single incident that ends trust. The copy is the brand surface here, so the CPO signs off at plan time and `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "Sentry issue alert sentry_alert.git_data_unavailable on op=git-data-unavailable (new); the existing host-side git_data_boot_fatal (stage luks_reopen) and Better Stack git_data_host_prd heartbeat stay as the host-originated signals"
  cadence: "per classified observation, throttled to one page per 30 minutes per issue"
  alert_target: "operator email (issue_owners -> ActiveMembers)"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf (applied on push to main by .github/workflows/apply-sentry-infra.yml; checked live by scripts/sentry-alert-live-fidelity.sh)"

error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), message-path capture with op git-data-unavailable and tags {reason, phase, user_id_hash}; pino warn line mirrored to Better Stack Logs"
  fail_loud: "Sentry issue 'git-data unavailable (<reason>)' plus the alert email; the user sees the inline workspace_storage_notice"

failure_modes:
  - mode: "git-data volume locked or not mounted after a reboot or replace (store_offline)"
    detection: "classifier on the app's own overlay or replication error, wrapper phrase 'git-data store is not mounted at'; host-side luks_reopen fatal also fires"
    alert_route: "sentry_alert.git_data_unavailable and sentry_alert.git_data_boot_fatal to operator email"
  - mode: "git-data host down or partitioned (host_unreachable)"
    detection: "classifier on ssh 'Connection timed out|Connection refused|No route to host' from the app's dial"
    alert_route: "sentry_alert.git_data_unavailable to operator email; git_data_host_prd heartbeat lapses about 6 minutes later"
  - mode: "store frozen for cutover (store_frozen)"
    detection: "classifier on wrapper phrase 'store is frozen for cutover'"
    alert_route: "sentry_alert.git_data_unavailable to operator email (accepted: pages the operator running the freeze)"
  - mode: "recovery push would rewind or replace a newer store tip after an overlay that failed (CPO C1)"
    detection: "pre-push overlay check in replicateToGitData; a non-ancestor store tip creates a soleur-store-tip-<sha12> rescue head; a failed check returns overlay_check_failed, skips the main push and reports through the existing git_data_replication_push path"
    alert_route: "existing replication Sentry report; the user sees the backup_failed card at the next session start"
  - mode: "classifier drift: the wrapper rewords a reject so the phrase no longer matches"
    detection: "wrapper phrase parity test in git-data-availability.test.ts fails in CI"
    alert_route: "red CI check on the PR that rewords the wrapper"
  - mode: "rule drift: emitter op or tag renamed without the rule"
    detection: "sentry-git-data-unavailable-alert-op-contract.test.ts fails in CI; sentry-alert-live-fidelity.sh flags a live mismatch daily"
    alert_route: "red CI check; scheduled drift issue"

logs:
  where: "pino warn line (feature git-data-availability, op git-data-unavailable, reason, phase, user_id_hash) shipped by Vector to Better Stack Logs source soleur-inngest-vector-prd; Sentry event"
  retention: "Better Stack Logs source retention; Sentry project retention"

discoverability_test:
  command: grep -c "git-data-unavailable" apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "1"
```

## Encryption Posture

The `.tf` edit adds a Sentry alert rule. It creates no persistent store and no new connection. The event travels over
the app's existing Sentry SDK connection.

```yaml
at_rest:
  - store: "none new — the change adds no store; the Sentry event lands in the existing Sentry web-platform project (an existing store, unchanged posture)"
    mechanism: "provider-managed:Sentry EU (de.sentry.io) data residency as already recorded for the web-platform project"
    evidence: "knowledge-base/engineering/architecture/diagrams/model.c4 sentry system description (DSN ingest de.sentry.io, DE residency)"
    defends_against: "nothing new; the event carries only a reason enum, a phase and a user_id_hash"
    does_not_defend: "a compromised Sentry account reading event metadata; it would learn that a hashed user saw a storage outage at a time"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:no new store is introduced"
in_transit:
  - connection: "web app -> Sentry ingest (existing)"
    enforced_at: "apps/web-platform/sentry.server.config.ts (existing @sentry/nextjs DSN transport)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised Sentry ingest endpoint"
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — wrapper phrase parity

**Property.** Every phrase the classifier matches for `store_offline` and `store_frozen` appears verbatim in a `reject`
call of the git-data transport wrapper. A reworded reject therefore turns CI red instead of making a real outage silent.

**Assembly.** The phrase constants exported from `server/git-data-availability.ts`, which are the only matcher inputs
(the chokepoint), and every `reject "…"` line in `apps/web-platform/infra/git-data-transport-wrapper.sh`. The test
iterates the EXPORTED constant array and never a re-typed list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reword the wrapper's "git-data store is not mounted at" reject | RED |
| 2 | Make the test iterate an empty array: export `[]`, or filter the constants before the loop (the guard's own dispatch) — it must assert the count of checked phrases is at least 5 | RED |
| 3 | Add a second `store_offline` phrase to the constant after a compliant first, with no wrapper counterpart | RED |
| 4 | Comment out the wrapper `reject` line but leave the text in a comment | RED (the test reads only uncommented `reject` lines) |
| 5 | Harness: replace the wrapper read with a fixture string that contains every phrase | RED (the test asserts it read the real file path and that the file has a `reject()` definition) |
| 6 | Must-PASS: the real wrapper, unmodified | GREEN |

### Guard 2 — paging rule matches the emitter

**Property.** The Sentry rule that pages "the operator has been alerted" matches exactly the `op` and tag the
availability emitter sends, on the message path, and routes to email.

**Assembly.** `GIT_DATA_UNAVAILABLE_FEATURE`, `GIT_DATA_UNAVAILABLE_OP` and `GIT_DATA_UNAVAILABLE_TAG_KEYS`, exported
from `server/git-data-availability.ts`; the comment-stripped `sentry_alert.git_data_unavailable` block across every
`.tf` file in `infra/sentry/`; and its `alert-reference.json` entry.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the rule's `value = "git-data-unavailable"` to another string | RED |
| 2 | Delete the rule block (the test must find exactly one block, so a zero-match loop cannot pass) | RED |
| 3 | Add a second `sentry_alert` matching the same op (double page) | RED |
| 4 | Switch the emitter to `reportSilentFallback(new Error(…))` (the Error path, where tags are lost) | RED (the unit test asserts the first argument is `null` and that the call runs inside `withIsolationScope`) |
| 5 | Comment out the `tagged_event` filter line | RED (HCL comments stripped before matching) |
| 6 | Must-PASS: the committed rule plus reference entry, with frequency 30 and the issue_owners → ActiveMembers route | GREEN |

### Guard 3 — no recovery push over a newer store tip

**Property.** While `soleur-overlay-pending` is present, `replicateToGitData` never runs its main `--force` push
unless every store branch tip that has a local counterpart is an ancestor of the local head or is referenced by a
pushed `soleur-store-tip-<sha12>` rescue head. After recovery, the store tip from before the outage stays reachable.

**Assembly.** The chokepoint is `replicateToGitData` (every caller passes through it); the marker path helper and the
check are exported from `server/git-data-availability.ts` and called only there. The test drives the real function
against a real `file://` store.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Invert the ancestry argument order (`--is-ancestor <localHead> <storeTip>`) | RED (store-strictly-ahead case loses the tip) |
| 2 | Check only the primary branch | RED (a second diverged branch case) |
| 3 | Treat a fetch failure as "check passed" | RED (marker plus failed fetch must skip the main push) |
| 4 | Clear the marker before the check passes | RED (crash-after-write and failed-check cases) |
| 5 | Write the marker after `fetchFromGitData` instead of before | RED (a fetch that throws before the write leaves no marker) |
| 6 | Harness: run the check against an in-memory fake git instead of real git | RED (the test asserts it created a real bare repo and reads its refs with `git for-each-ref`) |
| 7 | Must-PASS: fast-forward case pushes normally and clears the marker | GREEN |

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

No new architectural decision. This adds a second member to the existing ADR-025 lifecycle-notice family and an
alert rule to the existing ADR-031 Sentry-as-IaC root. The work makes a one-line edit to ADR-025's `## Decision`: it
names `workspace_storage_notice` and replaces the deleted `test/ws-known-types-guard.test.ts` pointer with
`test/ws-zod-schemas.test.ts` and `test/chat-message-exhaustiveness.test-d.ts`. This is a docs correction and does not
change the decision.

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
- **Count check.** `plugins/soleur/test/c4-count-parity.test.sh` counts only `sentry_cron_monitor` and is unaffected by a new `sentry_alert`. Phase 6 runs it to confirm.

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
| Classifier, record, notice wiring, wire frame, chat-copy, render | asks 2, 5 | asked |
| Sentry rule, alert-reference, README, op-contract test | ask 5 ("the operator has been alerted") | asked |
| Tester template, onboarding and runbook links | ask 3 | asked |
| `.pen` and screenshots | ask 1 | asked |
| Per-worktree markers and the fail-closed pre-push check in `git-data-replication.ts` | — | inferred — justification: safety. Without it the plan's own notice text is false and recovery destroys the sole copy of a tester's work (CPO C1, CTO U1); "neither alarms nor misleads" (ask 4) cannot hold while the overlay-failed overwrite path exists |
| Agent system-prompt directive | — | inferred — justification: ask 4's "neither misleads" contract; the agent would otherwise contradict the card (CTO U4) |
| ADR-025 one-line edit | — | inferred — justification: the ADR names a deleted guard test; the new variant must be recorded in the family it joins |
| Runbook "What users see" correction and redeploy hold | — | inferred — justification: the page lands in that runbook section; it currently states users see nothing, which the plan makes false (CCO, CTO U5) |
| #11716 and #13890 comments, follow-up issue for non-chat surfaces | — | inferred — justification: `wg-when-deferring-a-capability-create-a` and the CTO U1 ordering constraint |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 36 | Estimated changed lines: ~1,300 (about 55% tests)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the file and line thresholds trip, but the data-safety check (Phase 1) is the condition
  that makes the notice text honest (CPO C1/C2), so splitting it out would ship a notice whose wording is false, or a
  fix nobody can see. Ruled by CTO agent, 2026-12-11 (U1): fix in B-3. The work phase keeps the data-safety commits
  first and separately reviewable.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] **Data safety (CPO C1, CTO U1).** `test/git-data-replication-overlay-check.test.ts` passes against real git on a
  `file://` store: store tip strictly ahead, diverged and fast-forward cases; marker plus failed fetch skips the main
  push and writes `soleur-backup-pending`; a crash after the marker write keeps it; after recovery the pre-outage store
  tip is still referenced (`git for-each-ref` on the bare store). Implementation: `server/git-data-replication.ts`
  (pre-push check before the step-1 rescue listing) and `server/ensure-workspace-repo.ts` (marker written before
  `fetchFromGitData`).
- [ ] **Classifier.** `test/git-data-availability.test.ts` covers every reason, every excluded class and the `message`
  fallback; the wrapper phrase parity test reads the real `infra/git-data-transport-wrapper.sh` and checks at least 5
  phrases (Guard 1).
- [ ] **Positive control.** `test/git-data-availability-real-git.test.ts` classifies each real wrapper reject and a real
  ssh connect failure.
- [ ] **Variants.** `resolveStorageNoticeVariant` returns `stale_workspace` > `backup_failed` > `store_unavailable` >
  `null` from the two markers and the record; a test covers each and their precedence.
- [ ] **Delivery.** `test/workspace-storage-notice-dispatch.test.ts` passes: variant per evidence; re-sent on reconnect
  while evidence holds; live session-end notice only with an open socket and one per spell across 3 leaders × 2
  turns; closed socket at session end then next session start shows `backup_failed`; flag off writes no marker and
  sends nothing; success clears; excluded classes send nothing; erasure and reap leave no marker; census of every
  `replicateToGitData` and `ensureWorkspaceRepoCloned` dispatch site.
- [ ] **Agent directive (CTO U4).** The per-variant constant is appended to the system prompt in `cc-dispatcher.ts` and
  the legacy runner while the variant holds, and absent otherwise (test).
- [ ] **Client.** `test/chat-surface-workspace-storage-notice.test.tsx` passes: exact strings imported from
  `chat-copy.ts`; banned-word list absent from every variant (CPO C4); `role="status"`, no `role="alert"`;
  `streamState` and the working indicator unchanged by a mid-stream notice; a mismatched `conversationId` renders
  nothing; no duplicates per (conversationId, variant). `test/ws-zod-schemas.test.ts` and
  `test/chat-message-exhaustiveness.test-d.ts` cover the variant; an unknown frame type is still dropped.
- [ ] **Paging (Guard 2).** `test/sentry-git-data-unavailable-alert-op-contract.test.ts` passes with the emitter's
  constants IMPORTED; the emit is on the message path (`reportSilentFallback(null, …)` inside `withIsolationScope`) and
  the event carries `user_id_hash` from `hashUserIdForSentryTag`, never a raw id, stderr or `err.message`.
  `alert-reference.json` regenerated via `REGEN_CMD`; `bash scripts/sentry-alert-reference-gate.sh` passes.
- [ ] **Copy fidelity.** `chat-copy.ts` strings equal the approved copy in `## Domain Review` byte for byte; the
  template file equals the approved template text, template fields (`{{…}}`) only, with the scope-guard header (CPO C6) and the
  planned-maintenance variant (CPO C5).
- [ ] **Docs.** ADR-025 Decision names `workspace_storage_notice` and the live guard tests; `git-data-luks-cutover-5274.md`
  links the template, corrects "## What users see" and carries the redeploy hold; `alpha-tester-onboarding.md` links
  the template.
- [ ] **Types and C4.** `npx next typegen && npx tsc --noEmit` clean in `apps/web-platform`;
  `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] **Issue hygiene.** Comment on #11716 (overlay-failed slice covered); comment on #13890 (B-3 deployed in prd is a
  technical precondition of B-2's prd window); one follow-up issue filed for the notice on surfaces without a chat
  socket, with re-evaluation criteria. PR body uses `Closes #13891` only.
- [ ] **Review.** `soleur:engineering:review:user-impact-reviewer` runs and names the overwrite-on-recovery path.

### Post-merge (operator)

- [ ] **The rule is live (CPO C3).** After `apply-sentry-infra.yml` runs on main, `scripts/sentry-alert-live-fidelity.sh`
  reports `git_data_unavailable` matching `op=git-data-unavailable` with the email route. The "We've been alerted"
  copy is only true from this point; the deploy that ships the card follows the apply (the workflow runs on the same
  push).
- [ ] **B-3 in prd before B-2's prd window** (CTO U1, S1): `/health` reports the merge commit's build before #13890's
  window opens.
- [ ] **Planned-maintenance notice (CPO C5)** sent from the template before B-2's prd window: tracked as an item on
  #13890, not in this PR.

## Domain Review

**Domains relevant:** Product, Engineering, Marketing, Support, Legal (via the template scope guard)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Two batched rulings on 2026-12-11 (T1–T6, then U1–U6), recorded verbatim in
`knowledge-base/project/specs/feat-one-shot-keyward-b3-git-data-unavailable-13891/decision-challenges.md`. The second
batch made the plan fail-closed on data: the overlay-failed overwrite path is fixed in B-3 (U1), the notice is keyed to
per-worktree evidence (U2), delivery follows the approval-card precedent (U3), the agent is told (U4), non-chat surfaces
get a follow-up issue (U5), and the emit uses the message path with `user_id_hash` (U6).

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

### Legal (via CPO C6)

**Status:** reviewed (no CLO spawn)
**Assessment:** The template header routes any suspected data loss or exposure away from this template to an incident
(PIR) and the CLO for GDPR Art. 33/34 timing. The gdpr-gate plan audit found no regulated-data path in the file lists
(0 of 30 planned paths match the canonical regex); the only new personal-data-adjacent field is `user_id_hash`, a
peppered HMAC already used for Sentry tags.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead, soleur:marketing:copywriter
**Skipped specialists:** none
**Pencil available:** yes

**Brainstorm-recommended specialists:** none (no brainstorm; the CMO's copywriter recommendation was honoured).

#### Findings

- **CPO plan-time sign-off: approved with conditions C1–C7** (decision-challenges row CPO-C1..C7). C1 is met in this
  plan by the U1 pre-push check; C2 and C4 by the copy and its tests; C3 by the post-merge live-rule AC; C5 and C6 by
  the template; C7 by the wireframes.
- **spec-flow-analyzer:** 9 flows, 24 gaps. The two critical gaps (G1 overwrite on recovery, G2 session-end notice
  reaching almost nobody) and G3 (a false "may not be loaded" for users whose worktree was on disk) changed the design:
  per-worktree markers, three evidence-keyed variants, re-send on session start. G4–G9, G11, G16, G17, G20, G21 are
  covered by U3/U4/U5 and the test list; G10/G15 (no in-app all-clear) accepted for alpha (decision X1); G12 deferred to
  a follow-up issue; G18 accepted residual (CTO T3 dissent); G22 is the template pre-notice.
- **Wireframes:** wireframes ready for async review at
  `knowledge-base/product/design/chat/screenshots/` (`git-data-unavailable-notice-*.png`), source
  `knowledge-base/product/design/chat/git-data-unavailable-notice.pen`. Frames: stale_workspace at session start;
  backup_failed arriving mid-stream with the working indicator still visible; store_unavailable in a resumed
  conversation; side by side with the reconnect "workspace restored" notice; mobile 375px.

#### Approved copy (copywriter, 2026-12-11; implement verbatim, ASCII apostrophes)

| Variant | Title | Body |
|---|---|---|
| `stale_workspace` | `Latest version not loaded` | `We couldn't load the latest saved version of this project, so recent changes may be missing here. If so, wait for us before redoing them; we won't overwrite newer saved work. We've been alerted.` |
| `backup_failed` | `Not backed up yet` | `Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.` |
| `store_unavailable` | `Backups unavailable` | `Backups for this project are unavailable on our side right now, so changes made now may not be backed up yet. You can keep working. We've been alerted.` |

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
| 1 | Store volume not mounted; fresh graft | the user sends a first message | overlay marker stays; card `stale_workspace` renders once; agent directive present; Sentry event `reason=store_offline, phase=session_start` |
| 2 | Scenario 1, store back, user edits and the session ends | `replicateToGitData` runs | the pre-push check rescues the newer store tip as `soleur-store-tip-<sha12>`, the main push runs, both markers clear; the pre-outage tip is still referenced |
| 3 | Store still down at session end, socket open | session ends | `backup_failed` card renders live once; `soleur-backup-pending` written |
| 4 | Store down at session end, tab closed | user returns later on the same host | `backup_failed` card renders at the next session start until a push succeeds |
| 5 | Worktree already on disk, another user's call set the record | user starts a session | `store_unavailable` card only; never the "may not include" sentence |
| 6 | Notice arrives while a reply streams | frame lands | card appears; `streamState` and the working indicator unchanged |
| 7 | Two tabs on different conversations | notice for conversation A | renders only in A's view; B shows nothing |
| 8 | Reload during an outage | new session start | the card is re-sent while the evidence holds |
| 9 | Legacy runner, 3 leaders × 2 turns, push fails | each leader replicates | one live `backup_failed` notice per spell |
| 10 | `GIT_DATA_STORE_ENABLED` unset | any failure | no marker, no card, no event |
| 11 | Pin fault, authorization error, fence reject, first-session miss | failure | not classified; no card from the record; existing reports unchanged |
| 12 | Wrapper reworded | CI | Guard 1 parity test red |
| 13 | Old client during a rolling deploy | new frame | dropped at the zod boundary, no throw |

## Dependencies & Risks

- **Ordering.** B-3 must be in prd before B-2's prd window (#13890). Independent of B-1b.
- **Risk: the pre-push check is the first app-side write-path change since go-live.** Mitigated by real-git tests on a
  `file://` store and by being additive (it only adds rescue heads and can only skip a push that would otherwise lose
  data). It touches no hash-bound host file, so the #11716 deferral reason does not apply.
- **Risk: copy drift.** Mitigated by exact-string tests that import `chat-copy.ts` and a banned-word test.
- **Risk: false "We've been alerted".** Mitigated by Guard 2 in CI and the post-merge live-fidelity AC (CPO C3).
- **Residual (accepted).** A store that hangs after connecting, and a kill or timeout with no connect phrase, stay
  unclassified (CTO T3 dissent). The record is per process (CTO T1 dissent). Same-generation stale pushes outside the
  overlay-failed path remain #11716. Non-chat surfaces get data safety and the directive but no visible card (follow-up
  issue).

## Success Metrics

- During B-2's prd window, every tester who opens a session sees the right card, and no store tip from before the
  window is lost (operator check: `scripts/sentry-issue.sh` by `user_id_hash` lists exposed testers; rescue heads
  present where a tip diverged).
- The page reaches the operator within the 30-minute rule interval of the first classified observation.
- Zero tester messages asking "where did my work go" during the window.

## Sharp Edges

- Write the overlay marker BEFORE `fetchFromGitData`, not in the `catch`: a process killed mid-fetch must leave it.
- The ancestry check runs `--is-ancestor <storeTip> <localHead>`, in that order; the reverse order misses a store tip
  strictly ahead of HEAD (Guard 3 mutation 1).
- Treat exit 128 from `merge-base` (shallow clone, missing object) as "not an ancestor": rescue, never skip.
- `context_reset` has no conversation filter on the client; do not copy that arm. Copy `approval_request`'s.
- Do not add the frame to `BUFFERED_FRAME_TYPE_MAP` or the `stream_event` fall-through group.
- The Error path of `reportSilentFallback` loses tags to the pino mirror (#8629); the emit must be the message path.
- Use `hashUserIdForSentryTag`, not `hashUserId`, for the Sentry tag.
- Phrase constants are the only matcher inputs; the parity test iterates the exported array, never a re-typed list.
- The 3b all-clear asks testers to "end one session the usual way": at work time confirm a cc-runner tab close
  (`handleCcCloseQuery`, reason `disconnected`) runs `replicateAndReleaseCcWorktreeLease`, and if not, name the
  control in the template.
- Never commit a filled-in template; testers' names and channels stay out of the repo.
