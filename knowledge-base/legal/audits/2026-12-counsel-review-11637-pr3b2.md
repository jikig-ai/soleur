---
title: "Counsel review audit — #11637 PR-3b2 (credential broker, iron-proxy carrier, dark): the CLO L-i diff re-screen"
type: counsel-review
date: 2026-12-11
issue: 11637
pr: 13857
epic: 9842
head_read: "07b18111beb2b91f8d08ea3b07c52e02c249a385, plus two uncommitted coordinator edits in the worktree (apps/web-platform/test/infra/iron-proxy-image-pin.test.ts, .github/workflows/egress-chain-measure.yml), both covered in section 3.11"
merge_base: "87db69acd1ae1ef56b1324966b5c9a147e8b17d4 (the PR-3b1 merge)"
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-11
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto)"
disposition: "CLEAR for the merge of PR #13857 once three in-PR conditions land (C1, C2 and C3). All three are record or PR-body edits; none is a code change, and none needs re-attestation. No code in the diff refuses less or injects more than 87db69acd1 (CLO C2, 8.1). The diff ships dark: FLAG_CREDENTIAL_BROKER reads 0 in dev and prd (read from Doppler, 2026-12-11 18:09 UTC), b1Admit refuses every workspace, and the dispatcher passes no channelDepsFactory. The diff has no line under docs/legal/, plugins/soleur/docs/pages/legal/ or apps/web-platform/lib/legal/ (ADR-311 Decision 6). Not external counsel."
in_pr_conditions:
  - "C1 — knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md, section 15 item 4, the `flag-unreadable` bullet. The tag wording CTO fr2 R2 asked me to approve is APPROVED as written: (tags `mirror` (`0`/`1`) and `subreason`; `extra`: `flagsmith_configured`). The frequency clause in the same bullet is wrong against `reportBrokerFlagUnreadable`. That function keys its debounce class and fingerprint on the mirror value too, and it emits nothing for a fallen-back read at mirror 0. Replace 'reported once per process per subreason per debounce window, with no workspace or conversation id;' with: 'reported at most once per process per mirror value per subreason per 5-minute debounce window, at error level while the mirror reads 1, as a warning for a failed read while it reads 0, and not at all for a fallen-back read while it reads 0, with no workspace or conversation id;'. Section 15 is not on main, so edit in place with no Superseded marker and no frontmatter change."
  - "C2 — knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/decision-challenges.md, ruling L26a, its first bullet ('The broker read sends Flagsmith a fixed identifier `\"credential-broker\"` ...'). This statement is false, and it was my own ruling. `fetchRuntimeFlagsFromFlagsmith` (lib/feature-flags/server.ts) sends the identifier `org:<workspaceId>:prd`, built from role and orgId only. `getRuntimeSnapshot` never reads the Identity's `userId` field, so the value `\"credential-broker\"` that `resolveCredentialBrokerFlag` puts there never reaches Flagsmith. Append directly under that bullet: '> **Corrected 2026-12-11 (CLO L-i, #13857):** the identifier sent is `org:<workspaceId>:prd` (`fetchRuntimeFlagsFromFlagsmith`), the identity every runtime flag read for that workspace already uses, not `\"credential-broker\"`; the Identity `userId` value `\"credential-broker\"` is never sent. Traits `role` and `orgId` only, transient, no person id: the substance of L26a item 4 stands. See knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md section 3.2.'"
  - "C3 — The live body of PR #13857 is older than knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/pr-body.md. It lacks memo items 13 and 14, the AC-L16 read (CLO L24 and L28(c)), Guard 7 and the flag-unreadable observability line. Publish pr-body.md as the PR body before merge. In its Records bullet, after the 7c3a5392 read, add: 'The CLO L-i re-screen read both again on 2026-12-11 at 18:07 UTC at head 07b18111be: both private (knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md).'"
non_blocking:
  - "N1 — The plan's copy of the L32 text (plan, Review outcomes, the 'Closed vector (CTO R1, D1)' bullet) shortens the last sentence to 'The effect is on availability only' and drops '(item 10)'. The memo carries the full text. The shortened plan copy is still true. No change required."
  - "N2 — `reportSilentFallback` and `warnSilentFallback` send `extra: { err, ... }` on the `captureMessage` path. Every new emitter in this diff passes `null` as the error, so their Sentry events carry `extra.err = null`. This is wrapper behaviour already on main, it carries no data, and I rule it is not a field r3 counts. Recorded so a later reader does not flag it."
  - "N3 — The comment in server/credential-broker/flag.ts ('A constant: the flag is per workspace, and no person id reaches Flagsmith.') is true but reads as if the constant reaches Flagsmith. Recommended (not a condition): 'Never sent: getRuntimeSnapshot reads role and orgId only; no person id reaches Flagsmith.'"
  - "N4 — PR #13857 is a draft and CONFLICTING against main bae6968d70. The only conflicted file is plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md. Main's changes since the merge base touch no file on a refusal path. The resolving merge is covered by re-evaluation trigger 1 below."
re_evaluation_triggers: "1. A commit after 07b18111be (the main-merge resolution included) that changes any file under apps/web-platform/server/credential-broker/, server/egress-adapters/, server/egress-chain*, server/egress-forwarder.ts, infra/egress-forwarder.mjs, server/agent-env.ts, server/agent-runner-sandbox-config.ts, server/permission-callback.ts, server/sandbox-network-access.ts, server/approval/, lib/feature-flags/server.ts or infra/vector.toml, other than C1-C3 and a mechanical conflict resolution that keeps the branch side, re-opens this re-screen if it refuses less, injects more or emits a field section 15 item 4 does not list (CLO C2, L22). OR 2. Any change to the refusal condition in `resolveBrokerPosture`, or to the identity or traits `resolveCredentialBrokerFlag` reads with (L26a, L29). OR 3. Either GHCR package `jikig-ai/iron-proxy` or `jikig-ai/soleur-web-platform` reading anything but `private` (L24, L3). OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith workspace override of `credential-broker` on, before #13946 and PR-3c land. OR 5. A production path that spawns a hook or an injector, which makes memo section 15 item 13 a merge condition of that PR. OR 6. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14596.md (2026-12-24; trigger 1 above (server/approval/ changed, with log fields that section 15 item 4 does not list) fires on the merge of PR #14613 (Ref #14596) and is answered there; the outcome of the re-screen does not change); knowledge-base/legal/audits/2026-12-counsel-review-14595.md (2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (PR #14745 (#11637); trigger 1 above fires on the merge of that PR and is answered there); knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md (2026-12-27, PR #14790 (#14436): the statement that the vendored `transform.proto` rests on private reproduction is superseded there; the signed body below is unchanged); knowledge-base/legal/audits/2026-12-counsel-review-14436.md (2026-12-27, PR #14790 (#14436): trigger 1 above does not re-open for the comment-only header change of `transform.proto`; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): triggers 1 and 2 above, on the merge of that PR, for the unreadable-flag rule and the legal texts that go with it; answered there); knowledge-base/legal/audits/2026-12-counsel-review-14892-pr4.md (2026-12-29, PR #14894 (#14892): trigger 1 above fires on the merge of that PR, because checked GraphQL reads then get the credential, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14893-phase1.md (2026-12-29, PR #14940 (#14893): trigger 1 above fires on the merge of that PR, for a handshake field and a report that memo section 15 does not list, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md (2026-12-28, PR #14883 (#14436): trigger 1 above does not re-open for `require_tls` on the secrets rules and the comment changes; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (2026-12-30, PR #15033 (#14436): trigger 1 above, on the merge of that PR, for one more removed header, two log fields, one log line and the memo markers; answered in its addendum of that date); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, by its letter only, for report fields under server/approval/; answered there)"
---

# Counsel review audit — #11637 PR-3b2 (PR #13857): the L-i diff re-screen

This is the CLO L-i diff re-screen that the plan's Operator Holds gate requires ("Gate (CLO, L-i; scope extended by CLO L10 and L20)"). It covers the CLO rows L1 to L32 in `decision-challenges.md`. The authority is the CLO agent function (Soleur-as-tenant-zero v1). The operator keeps a veto. External counsel is reserved for the frontmatter re-evaluation triggers. This output is draft material, not legal advice.

## 1. Method

- **Head read.** `git rev-parse HEAD` gave `07b18111beb2b91f8d08ea3b07c52e02c249a385`, which equals `headRefOid` on `gh pr view 13857` (OPEN, draft, CONFLICTING). The diff under review is `git diff origin/main...HEAD`, with merge base `87db69acd1`. Two coordinator edits made after this re-screen was assigned sit uncommitted in the worktree, and section 3.11 covers them.
- **Issue states,** read on 2026-12-11 with `gh issue view`: #11637, #13871, #13946 and #13948 are OPEN. #13946 and #13871 are both milestoned "Phase 4: Validate + Scale".
- **Citations.** Code is cited by function, constant or test title, never by line number.
- **Tests run at the head** (worktree state, including the uncommitted Guard 3 edit), as single targeted files with `vitest run`. Result: 7 files, 513 tests passed. The files:
  - `test/infra/iron-proxy-image-pin.test.ts`
  - `test/credential-broker/conformance/verdict-freeze.test.ts`
  - `test/credential-broker/b1-seam.test.ts`
  - `test/credential-broker/flag.test.ts`
  - `test/egress-chain/line-scrub.test.ts`
  - `test/credential-broker/vend-decision.test.ts`
  - `test/credential-broker/dark-boundary.test.ts`
- **Live reads,** all read-only:
  - `gh api` for the GHCR packages;
  - `doppler secrets get` for `FLAG_CREDENTIAL_BROKER` and `LOG_LEVEL` in dev and prd;
  - `gh run view` for the three A-5 runs;
  - the jobs of the `apply-web-platform-infra.yml` runs created since 2026-12-10 22:00Z;
  - the bodies and comments of #13946 and #13948.
- **Register lint.** `bash scripts/lint-legal-registers.sh` reported `11 assertion(s), 0 failed` before this file was written. This file avoids the determination-shaped producer pattern.

## 2. The six explicit confirmations

### 2.1 GHCR and GitHub visibilities (AC-L16, CLO L24) — both `private`

These reads were made on 2026-12-11 between 18:07:19Z and 18:07:23Z, at head `07b18111be`.

| Read | Result |
|---|---|
| `gh api repos/jikig-ai/iron-proxy --jq .visibility` | HTTP 404: no such repository. The name is a package, not a repository. |
| `gh api repos/jikig-ai/soleur-web-platform --jq .visibility` | HTTP 404: no such repository. The name is a package, not a repository. |
| `gh api /orgs/jikig-ai/packages/container/iron-proxy` | `private`, linked repository `jikig-ai/soleur`, updated 2026-12-06T21:55:54Z |
| `gh api /orgs/jikig-ai/packages/container/soleur-web-platform` | `private`, linked repository `jikig-ai/soleur`, updated 2026-12-11T17:39:35Z |

The memo's L24 text names the package endpoint, and that is the read of record. Both packages are `private`, so CLO L3's reliance on private reproduction of the vendored `transform.proto` and the baked binary holds at this head. Visibility belongs to the registry, not to a commit, so this read covers this moment only. Obligation 11's recurring read is tracked in #13946.

### 2.2 R1's flag read: traits `role` and `orgId` only, no user id — CONFIRMED in substance; the identifier is not `"credential-broker"` (C2)

**All production reads go through one function.** There are four production readers of the broker flag:

- `readBrokerFlagForDispatch`, the dispatcher's cold-dispatch `Promise.all` leg;
- `brokerFlagReadsOff`, the warm re-read;
- `resolveVendGate` in `server/approval/vend-gate.ts`;
- `resolveCredentialBrokerFlag` called from the hook's channel deps.

Every one of them reaches Flagsmith only through `resolveCredentialBrokerFlag`, then `readCredentialBrokerFlagDetailed`, then `readRuntimeFlagDetailed`, then `getRuntimeSnapshot(role, orgId)`, then `fetchRuntimeFlagsFromFlagsmith`.

**What Flagsmith receives.**

- `getIdentityFlags(identifier, traits, true)` is a transient identity.
- The traits are exactly `{ role: "prd", orgId: workspaceId }`.
- The identifier is `org:<workspaceId>:prd`.

**No user id is sent.** `getRuntimeSnapshot` takes only role and orgId, so the Identity's `userId`, `email` and `subscriptionStatus` never leave the process. No other trait is sent.

**What L26a got wrong.** L26a recorded the identifier as `"credential-broker"`. That was false at 7c3a5392 and is false now. The `"credential-broker"` string is the Identity's `userId` field, which is never sent.

**Why the ruling still stands.** The identifier is the one every runtime flag read already sends for that workspace, so it adds no data category, recipient or purpose. The L26a item 4 ruling (no memo text, no register edit) stands. The record must still be corrected in place: that is C2. This is not a change in the diff (`fetchRuntimeFlagsFromFlagsmith` is unchanged from main), so trigger 2 of L26a does not fire.

### 2.3 `app_container_warn_filter` and the 4.5 s revocation budget — CONFIRMED

**The journald scrub path (B-3, L21).**

- **The hook's output.** `spawnEgressChain` spawns the hook with stdio `["ignore", "pipe", "pipe", "pipe"]`. The injector's output reaches the dispatcher only through the hook's stdout and stderr.
- **The scrub.** Each line passes `pipeScrubbedLines` (`server/egress-chain/line-scrub.ts`). That function keeps only `level`, `host` (an exact inject host or `other`), `status` and `method`. Every other part of the line is dropped, and so is any non-JSON line, such as a stack trace.
- **What is logged.** A child line at warn level or above is logged with `log.warn` and the fields `session`, `generation`, `stream`, `child_level`, `host`, `status` and `method`. Anything below warn is logged with `log.debug`.
- **Debug lines never reach production storage.** The production logger level is `info`: `server/logger.ts` uses `LOG_LEVEL || (isDev ? "debug" : "info")`. `LOG_LEVEL` is absent from Doppler dev and prd and from every file under `infra/` and the Dockerfile. So a debug line is not emitted at all, and it reaches neither journald nor Better Stack.
- **The Vector filter.** `infra/vector.toml` `[sources.app_container_journald]` matches `CONTAINER_NAME = ["soleur-web-platform"]`. `[transforms.app_container_warn_filter]` keeps pino lines with `level >= 40` and keeps non-JSON lines.
- **The container name on every web host.** The live app container is started as `--name soleur-web-platform` both by `ci-deploy.sh`, which runs on every web host (web-1 and web-2), and by `cloud-init.yml`, which bootstraps a fresh host. The filter therefore matches the app container on every web host.
- **The canary container.** `soleur-web-platform-canary` is not matched by this source. It is a pre-promotion probe container (`--restart no`, removed before the live container starts) and serves no user session, so no chain can run in it.
- **vector.toml is unchanged.** The diff does not touch `vector.toml`, and main's changes since the merge base do not either.

**Local persistence.** Warn-level scrubbed lines persist in the host journal (under the 1 GB cap) as well as in Better Stack for 90 days. They carry only the item 4 fields, and memo marker 2 (under section 2) states this correctly.

**The 4.5 s revocation budget (Guard 7)**, against the PR body's Guard 7 bullet:

- **The constants.** `VEND_REVOCATION_BUDGET_MS = 4_500`, `VEND_FLAG_READ_DEADLINE_MS = 5_000`, `VEND_WEB_READ_DEADLINE_MS = 5_000`, `VEND_CONSUME_MIN_WINDOW_MS = 1_000` and `VEND_CREATE_HOOK_DEADLINE_MS = 5_000` (3,000 + 2,000), all in `vend-limits.ts`.
- **Where the budget starts.** In `createInterceptor`'s `gate`, `st.deadlineAt = budgetNow() + VEND_REVOCATION_BUDGET_MS` is set as the gate's flag read starts. That read keeps its own 5 s, and a timeout there refuses `flag-off` / `read-failed`.
- **What runs under it.** The web read and `decideVend`'s flag read, list and consume each run under `withinBudget`, which uses min(own deadline, time left). With no time left the call is never made, and the request is refused with that call's timeout reason.
- **Consume.** A consume with less than 1 s left is refused as `approval-unavailable` / `consume-timeout` without being called.
- **Create.** Create is bounded at 5 s and refuses `create-timeout`.
- **The worst case.** The PR body's 30 s cache + 0.2 s + 4.5 s = 34.7 s is sound. The 0.2 s is the per-attempt timeout, which bounds how late an answer read before the flip can land in the cache. A retry re-evaluates the flag, so it cannot carry a stale on-answer.
- **Direction.** Every change in this group only refuses sooner, with existing reason codes. It refuses nothing less.

### 2.4 Memo section 15 item 4: the `mirror` / `subreason` tag wording — APPROVED; the frequency clause is not (C1)

**The code.** `reportBrokerFlagUnreadable` in `server/credential-broker/b1-seam.ts` sets:

- `op: "flag-unreadable"` under `feature: "egress-chain"`;
- `tags: { mirror: "1" | "0", subreason }`;
- `extra: { flagsmith_configured }`;
- fingerprint `["egress-chain-flag-unreadable", "mirror-1" | "mirror-0", subreason]`;
- debounce class `egress-chain-flag-unreadable:mirror-<0|1>:<subreason>`.

It returns early, with nothing emitted, for `fell-back` at mirror 0.

**The tags.** Both tags are closed sets of configuration state. Neither carries an id or personal data. The item 4 wording "(tags `mirror` (`0`/`1`) and `subreason`; `extra`: `flagsmith_configured`)" equals the code, and the closed-set paragraph ("`subreason` is `read-failed` or `fell-back`, `mirror` is `0` or `1`") equals it too. Approved as written.

**The frequency clause.** "reported once per process per subreason per debounce window" is false against the same function. The debounce is per mirror value too, so a flip can produce two events per subreason in one window. At mirror 0 a fallen-back read is never reported.

The ADR-325 text, the plan and pr-body.md already carry the correct wording. Only the legal record lags. C1 gives the replacement text.

### 2.5 The L32 sentence — ACCURATE against the code

**Where it is.** The memo's item 14 carries the L32 text verbatim after "because a failed or fallen-back read then refuses at stage `flag-unreadable`." The plan carries it, slightly shortened (N1).

**Checked against the code, claim by claim:**

- **"does not depend on the workspace's own flag".** `resolveBrokerPosture` refuses at `flag-unreadable` when `flag.on !== true`, the subreason is `read-failed` or `fell-back`, and `credentialBrokerMirrorOn()` is true. A failed or fallen-back read returns no workspace value, and `b1Admit` is never reached on this branch. The claim is true.
- **"every session that runs the repository lifecycle ... in every production workspace".** The dispatcher reads the flag for every session with `mode.runRepoLifecycle`. It calls `resolveBrokerPosture` for every such session whose read is non-null, whatever the web-access grant. `runRepoLifecycle` implies a writable sandbox. The claim is true.
- **"no GitHub token in its sandbox"; "a session already running keeps the posture"; "dispatcher-side tools keep their own token".** These match item 10. A later read is `brokerFlagReadsOff`, which only disposes a live chain. True.
- **"availability only".** No token is minted, and no new recipient receives anything. True.

**The legal reading** I gave in L32 stands. It is not a personal-data breach and not an availability-of-personal-data event, because no personal data is lost or made unavailable. Terms and Conditions section 10.2 gives no availability undertaking.

### 2.6 L29 / L30: `readBrokerFlagForDispatch(activeWorkspaceId)` never receives an empty id — CONFIRMED

The only production call is in `realSdkQueryFactory` (`cc-dispatcher.ts`): `mode.runRepoLifecycle ? readBrokerFlagForDispatch(activeWorkspaceId) : Promise.resolve(null)`. `activeWorkspaceId` is `activeWorkspace.workspaceId` from `resolveActiveWorkspace`, and that call runs only after `getFreshTenantClient(args.userId)` succeeds.

**The user id is checked first.** The tenant client's mint (`mintFounderJwt`) throws unless `userId` matches `TENANT_USER_ID_RE`, a UUID pattern. So a dispatch with an empty or malformed user id throws before the workspace is resolved, and an `ok: false` resolve throws `WorkspaceNotReadyError` before the `Promise.all`.

**Every branch returns a non-empty id.** `resolveActiveWorkspace` returns one of:

- the UUID-checked `userId` (the solo branch and the clean non-member reset);
- a claim read from `user_session_state.current_workspace_id`, a `uuid` column (migration 079), and admitted only after a membership row matches it.

Neither can be empty.

**The item 14 sentence holds.** It reads "A read made with no workspace id resolves off at either mirror value, but the dispatcher passes the session's workspace id at every cold dispatch". Both halves are true:

- `resolveCredentialBrokerFlag` returns `no-workspace` for a falsy id.
- `resolveBrokerPosture` resolves `no-workspace` to `off` with no report, at either mirror value. Two rows in `b1-seam.test.ts` cover it, and both pass: "flag unresolvable (no-workspace), mirror 0: off, as today", and the `no-workspace` assertion inside "flag off, mirror 1: off …".

L30's `error_class` conditions are met:

- `errorClass` in `server/errno-code.ts` returns only literals from `Error`, `TypeError`, `RangeError`, `SystemError` and `other`.
- It matches by `instanceof`, or by the exact constructor name for `SystemError`, and never passes a name or message through.
- The events that carry `error_class` are `group-kill`, `dispose`, `reap-kill`, `reap-scan`, `reap-dirs`, `dir-cleanup`, `broker-session-files` and `askpass-write`. That is exactly the set item 4 names.

## 3. The gate scope (L10, L20, L21, L28)

### 3.1 Ships dark (AC-Dark, ADR-311 Decision 6) — MET

- **The flag mirror.** `FLAG_CREDENTIAL_BROKER` reads `0` in Doppler `soleur/dev` and `soleur/prd` (read 2026-12-11 18:09:52Z). The diff sets it to 1 only inside tests.
- **No admission.** `b1Admit` returns `STORE_ABSENT` for every workspace (Guard 12).
- **No spawn.** The dispatcher's one `startBrokerChain` call passes no `channelDepsFactory`, so it refuses `spawn-failed` / `no-channel-deps` before any spawn. `spawnEgressChain` has exactly one production caller, in `b1-seam.ts`.
- **No legal-document change.** The diff has no file under `docs/legal/`, `plugins/soleur/docs/pages/legal/` or `apps/web-platform/lib/legal/`. The only `knowledge-base/legal/` change is the DPIA memo. So there is no legal-doc-shas re-pin and no TC_VERSION bump.
- **What is live at flag 0.** Product copy (the AC-B16 `broker_off` texts and agent prompt texts) is not public or legal wording. At flag 0 the prompt changes only as the PR body declares (CPO P5).

### 3.2 No change refuses less than 87db69acd1 (CLO C2, 8.1) — MET

**The verdict freeze.** `verdict-freeze.test.ts` holds every row of `cases.ts` to `VERDICTS_87DB69ACD1`, and it passes. The only allowed subreason split is `10e`: `outside-allowlist` becomes `no-repository`, on the same outcome and reason (L1).

**The cases.ts diff, read in full, changes no verdict column of an existing row:**

- Row 10e moves to its own row with the new subreason.
- Rows 45a to 45e gain only `ctx: { read: true }`, which is text.
- The added rows (12h to 12k, 29b, 49a to 49i and others) are new.

**The core diff, by file:**

- **`classify.ts`** — `unresolved` changes from `outside-allowlist` to `no-repository`: the same deny and reason. `isMethodOverrideQuery`, `contentEncoding` and the route rules are unchanged.
- **`intercept.ts`** — Three changes, all refusing more or sooner:
  - deadlines on the flag, web and create reads;
  - the revocation budget;
  - the `read` text flag.

  The latch is unchanged.
- **`vend-decision.ts`** — The budget, and the consume minimum window, which refuses more. `DecidedVendReason` is a type narrowing only.
- **`intercept-contract.ts`** — `chain-dead` leaves `BrokerDenyReason`. This is a type change only.
- **`translate.ts`, G8 `Host` synthesis** — It is as the gate prescribes:
  - `["Host", request.host]` is appended only when the header map has no `host` key in any case (a value-less key counts) and `request.host` is non-empty;
  - a present key is never replaced or duplicated;
  - `duplicateHeaders: true` is kept;
  - the core's `bindHost` still binds;
  - rows 12h (adapter only), 12i, 12j and 12k are present, and existing rows are unchanged.

  This makes the iron-proxy carrier work at all, since iron-proxy never sends `Host`. It is within the scope L10 recorded, and it narrows no refusal of the core.

### 3.3 CLO L20: the CONNECT gate — MET

`admitsConnect` in `server/egress-adapters/iron-proxy/connect.ts` admits a tunnel only when every one of these holds:

- the method is exactly `CONNECT`;
- there is no tunnel context and the body is empty;
- `host` is `<inject host>:443`, `url` is `//<host>` and `sni` is the host;
- there is exactly one `Proxy-Authorization` value under any case of the name;
- the value's sha256 equals the 32-byte verifier under `timingSafeEqual`.

Anything else returns false, which is an explicit REJECT with the internal reply, and so does any thrown value. With no verifier yet, every CONNECT is refused.

The rows in `connect.test.ts` cover:

- no header;
- a wrong value;
- two headers;
- another chain's credential;
- the upstream-only credential;
- the verifier presented as the credential;
- the positive control on all four hosts;
- a source pin on constant time and no module state.

The cross-phase contract test (`forwarder-connect-contract.test.ts`) feeds the forwarder's real head to `admitsConnect`.

The arm line and credential custody (L19, L14) are also met. In `infra/egress-forwarder.mjs`, stdin is read only in chain mode (`EGRESS_INJECT_HOSTS` set). One line is accepted. A refused line yields `egress-forwarder-arm-refused` plus a closed-set event and is never echoed or logged. Neither credential is in argv or env.

### 3.4 The brokerLive env census exemption (CTO and CLO fork 10) — MET

All five conditions hold:

- **brokerLive alone.** `BROKER_PLACEHOLDER_ENV_NAMES` holds exactly `GH_TOKEN`, `GIT_ASKPASS`, `GIT_INSTALLATION_TOKEN`, `GIT_USERNAME` and `GIT_TERMINAL_PROMPT`. They leave the deny census only when `brokerLiveHosts` is passed, and that is passed only for a live chain.
- **The stand-in.** It is `soleur-stand-in-` plus 16 random bytes in hex, made by `standIn()` per session, and is never token-derived. `assertBrokerLive` throws if an installation token is also present or the stand-in is malformed.
- **Every other name stays denied.** Every other census name (including `GH_ENTERPRISE_TOKEN`) stays denied.
- **Flag-off is byte-identical.** With `brokerLiveHosts` absent, the census and the env are unchanged.

### 3.5 Memo section 15 items 1 to 14 and the section 7 Superseded markers — ACCURATE except item 4 (C1)

**The markers.** The five Superseded markers (section 2 hook row, hook-markers row, R1, section 6 ground 1, Q-1) and the section 14 item 3 pointer are present and conditioned on the merge of PR #13857.

**The frontmatter.** `addendum_2026_12_05` carries the L27 tail verbatim.

**Item 4's field lists against the emitters:**

| Item 4 entry | Emitter | Result |
|---|---|---|
| The chain-dead line and event | `markChainDead` | Matches |
| `chain-refused`, pino-only for `scope-empty`, `web-off` and `flag-unreadable` | `reportEgressChainRefused` | Matches |
| `spawn-step-failed`, `chain-live`, `token-expiry`, `chain-ended` and `channel-dep-timeout` | `disposeEgressChain` and `noteDepTimeout` | Matches, field for field |
| `hook-fault` | `reportHookFault` | Matches |
| The child lines | `pipeScrubbedLines` (section 2.3) | Matches |
| The forwarder's chain-route events and `route-events-suppressed` | `server/egress-forwarder.ts` | Matches |
| The cleanup events, `broker-session-files` and `askpass-write` | `egress-chain.ts`, `broker-session-files.ts`, `cc-dispatcher.ts` | Matches |

I found no emitted field outside the list, so r3 does not fire (see N2 on `extra.err`). The one defect in item 4 is the frequency clause (C1).

**The scoped mint and the dispatcher-side lines.** These match `mintScopedInstallationToken`: `installationId`, plus `status`, `reason`, or `repositorySelection`, `repositoryCount` and `permissionKeys`.

**Items 2, 8 and 11 (custody, the closed set and the router).** These match `connect.ts`, the handshake and the forwarder (3.3).

**Item 10 (token scope).** This matches:

- `BROKER_TOKEN_PERMISSIONS`: the six entries `contents`, `pull_requests`, `issues` write and `metadata`, `actions`, `checks` read (F4, L11);
- the readback refusals in `mintScopedInstallationToken`, which require `selected`, the allowlist and no excess permission, and revoke on a refused readback;
- no `tokenCache` use;
- the refused postures of `resolveBrokerPosture`.

**Item 12 (A-5 mirror limb).** This matches the provenance file and the runs (3.6).

**Item 13 (B-3 owed before B-2) and item 14.** These stand. The #13946 lines for 13(a) and 13(b) are present.

### 3.6 A-5 against the runs, obligations 2, 6 and 7, and AC-L8 — MET

**The three runs.** `gh run view`:

| Run | Role | Conclusion | Time |
|---|---|---|---|
| 47706845678 | mirror | success | ended 2026-12-06 21:57:13Z |
| 47725888587 | verify | success | started 2026-12-07 00:58:13Z, 3 h 01 min after the mirror ended |
| 47901194358 | verify | success | 2026-12-07 19:35Z |

**No zot recut or replace since.**

- The provenance file measured this up to 2026-12-10 22:52Z.
- I re-read the 5 `apply-web-platform-infra.yml` runs created since 2026-12-10 22:00Z. In each, `registry_host_replace`, `registry_luks_recut`, `registry_store_restore` and `registry_region_migrate` concluded `skipped`. I confirmed the job names exist in those runs.

So verify 47901194358 is still the latest relative to zot.

**Obligation 2 (private GHCR, no fallback, the release cannot select test mode).**

- `fetch-iron-proxy-binary.sh` accepts `--mode release|test` only. In release mode it reads `ghcr.io/jikig-ai/iron-proxy`, and it fails closed (`SOLEUR_IRON_PROXY_FETCH_FAILED`) with no fallback.
- `reusable-release.yml` calls it with `--mode release` only.

**Obligation 6 (Guard 3 by exact path).** The guard passes at the head, and section 3.11 covers its two new entries.

**Obligation 7 / AC-L8, option (b): CONFIRMED.** I give here the CLO confirmation that the dependency-review addendum says is owed at L-i.

- The iron-proxy image stays out of `REQUIRED_PINS` in `scripts/registry-pull-path-health.sh`. That list holds three `soleur-web-platform` pins and `soleur-inngest-bootstrap`, and `FLOOR=4` is unchanged.
- The binary reaches production only inside `soleur-web-platform`, which is cosign-verified at deploy.
- The restore path is the release fetch, which refuses an unsigned or wrongly signed index under the `iron-proxy-cosign.env` identities.
- `ci-deploy.sh` defaults `IMAGE_VERIFY_MODE` to `enforce`, and no tracked production config sets `warn` (AC-L9).

### 3.7 Disposal, process group, `/dev/shm`, B-1 bypass (R2, R3, R9, R10, R14) — MET at the level the dark merge exercises

- **R14: no production bypass of the B-1 seam.** `startBrokerChain` accepts only an admission that `resolveBrokerPosture` issued (a `WeakSet`). `b1Admit` refuses every workspace. `__sessionScopeOrRefuseForTests` is a test seam with one production caller.
- **R2 and R3: disposal and token revocation.** `disposeEgressChain` and `markChainDead` revoke the token, mirror `token-revoke-failed`, kill the process group and remove the directory. The reaper's events are in item 4.
- **R9 and AC-L6: `/dev/shm`.** The Phase 1.5 measurement (`bwrap-dev-shm`) shows the sandbox does not see the host `/dev/shm`. The coordinator's workflow edit (3.11) re-runs AC-L6 on an Agent SDK bump.
- **R10: the process group and the 60-minute residual.** The hook leads the group, and dispose kills `-pgid`. The 60-minute token-expiry residual is recorded in item 10.

None of these paths runs in production at merge, because no chain spawns.

### 3.8 L28(a): the per-session CA copy name — MET

`prepareBrokerSessionFiles` writes `.soleur-session-ca-<32 hex>.pem`, with the hex from `randomBytes(16)`. The name carries no conversation, workspace or user id, and teardown removes the file. The sweep is capped at 512 entries and 16 matches, and its held check is by basename (CTO fr2 R4).

### 3.9 Follow-up records (L2, L25, L28(b), L31(a), CPO P6) — MET

**#13946** (OPEN, milestone "Phase 4: Validate + Scale", the same milestone as #13871) carries:

- the two B-3 lines (item 13(a) and 13(b));
- the D1 `mirror eq 1` alert line;
- the CPO P6 lines;
- obligations 9 and 11.

**#13948** carries:

- the L28(b) `listLive` binding line;
- the L31(a) line that sets `session` from `binding.conversationId`, overwriting any value the hook sent.

### 3.10 L9: FR-S2 with a real dev token — NOT ENGAGED

FR-S2 moved to #13946 (CTO 2026-12-11), and no real-token run happened in this PR. The measure workflow's P-c rows use the job's own `github.token` (contents read) against the public `jikig-ai/soleur`. That token is masked first, passed through a 0600 file, unset after use and redacted from the printed results. This touches no personal data and no App installation, so the L9 conditions do not apply.

### 3.11 The coordinator's two post-assignment edits (uncommitted at the time of this read)

1. **Guard 3 `ALLOWED_FILES` gains `scripts/token-sweep-registry.tsv` and `plugins/soleur/test/token-sweep-registry.test.sh`, by exact path. ADMITTED.**
   - **Contents.** Neither file contains:
     - the pin digest `727da0cc35a6…`;
     - the binary sha256 `ffc438b55c10…`;
     - any other 64-hex value from the provenance file or the fetch script;
     - `ghcr.io`, `quay.io` or `docker.io`;
     - `@sha256`;
     - an `iron-proxy:` tag.

     They name only the Guard 3 test path, the provenance file path and a case-insensitive `iron…proxy` grep pattern.
   - **Use.** Both are dev tooling (the ship preflight's registry and its contract test), read only by preflight and CI, and they ship to no host.
   - **What does not change.** The addition admits no path under `server/` and narrows no pattern, so PR-3b1 trigger 3 does not fire. "No file on that list configures a production host to pull or run the image" (memo section 14 item 3) stands.
   - **The test.** Guard 3 passes with the edit in place.
2. **`egress-chain-measure.yml` `pull_request.paths` gains `apps/web-platform/infra/sandbox-canary-argv.json`, with a pinning assertion. ADMITTED.** The change only triggers a run: an Agent SDK bump re-runs AC-L6. It refuses nothing less and handles no data.

Both edits must be committed as they stand. Any further change to `ALLOWED_FILES` falls under re-evaluation trigger 1.

## 4. Per-artifact verdicts

| Artifact | Verdict |
|---|---|
| DPIA memo, section 15 items 1-3 and 5-14, the markers, the section 14 item 3 pointer and `addendum_2026_12_05` | APPROVED as written |
| DPIA memo, section 15 item 4 | APPROVED once C1 lands (tag wording approved; frequency clause replaced) |
| `decision-challenges.md` L26a | CORRECTION C2 owed (record only; the ruling's substance stands) |
| PR #13857 body | C3 owed (publish pr-body.md and add the L-i read) |
| `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`, addenda under obligations 2, 6, 7, 9, 10 and 11 | APPROVED; obligation 7 option (b) confirmed |
| Production diff under `server/`, `lib/feature-flags/` and `infra/` | APPROVED: dark, refuses nothing less, no unlisted field |
| Guard 3 `ALLOWED_FILES` additions; measure workflow path trigger | APPROVED (3.11) |

**Overall:** CLEAR for the merge of PR #13857 on C1, C2 and C3. These are two record edits and one PR-body publish. CI does not check them, and no re-attestation is needed once they land as written. The operator merge hold (`Operator-authorizes: merging PR-3b2`) is separate and unaffected.

Verdict: CLEAR for merge — conditions C1 (memo section 15 item 4 frequency clause), C2 (L26a identifier correction) and C3 (publish pr-body.md with this L-i read as the PR body) land before merge; none is a code change and none needs re-attestation.

## Post-sign-off record (lead, not a re-attestation)

- **Paths.** The plan and spec moved to `knowledge-base/project/plans/archive/` and `knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/` (69b21ee8a5). The C2 and C3 paths above are repointed there; nothing else in this audit changed.
- **Trigger 1 evaluated** for the two commits after 07b18111be that touch `server/credential-broker/vend-agent-text.ts`: ed93ed9d7d renders the `host-spelling` line from `GITHUB_INJECT_HOSTS` instead of a literal, and the escalated review round renames those four locals and corrects two comments. The rendered text is byte-identical (pinned by `vend-agent-text.test.ts`), no refusal changed, nothing is injected and no field is emitted, so trigger 1 is not reopened.
- **C1-C3.** C1 and C2 landed in b85b0c1d44. C3: the Records sentence is in `pr-body.md` and the file is published as the PR body.
