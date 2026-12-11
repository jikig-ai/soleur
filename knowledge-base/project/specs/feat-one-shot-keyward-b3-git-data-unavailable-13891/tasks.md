---
plan: knowledge-base/project/plans/2026-12-11-feat-git-data-unavailable-state-and-tester-template-plan.md
issue: 13891
lane: cross-domain
---

# Tasks: keyward slice B-3 (#13891)

Lane: `cross-domain` (default; no `spec.md` carries a lane for this branch). Approved copy and tester template text:
`approved-copy.md` in this directory. Wireframes: `knowledge-base/product/design/chat/git-data-unavailable-notice.pen`.

## Phase 0: Setup

- [x] 0.1 Load `soleur:typescript-node`, `soleur:nextjs-react`, `soleur:ai-elements`; read the `.pen` screenshots.

## Phase 1: Data safety (CPO C1, C10; CTO V1, V2, V3; CLO L1) — `fix(data-safety):` commits, SHA range in PR body

- [x] 1.1 RED: `test/git-data-replication-prepush-check.test.ts` (real git, SHALLOW `file://` store: ahead, diverged, fast-forward no rescue, moved tag, fetch landing nothing throws, concurrent calls serialized, merge-base behind HEAD, merge-base exit 128, pre-outage tip still referenced; fake transport holds the pipe open; assert every push in a sequence); `test/git-data-markers.test.ts` (path, deny-root, orphan sweep, reap, erasure incl. retained workspace, member removal).
- [x] 1.2 GREEN: `server/git-data-rescue.ts` (leaf: `createRescueBranch`, `preserveStoreTip`, `isFirstSessionStoreMiss`); `server/git-data-markers.ts`; unconditional check + keyed serialization + `GitDataPrePushCheckError` in `server/git-data-replication.ts`; overlay marker in `server/ensure-workspace-repo.ts`; `reapWorkspace`, `deleteAccount`, `removeWorkspaceMember` clean-up.
- [x] 1.3 Guard 3 mutation matrix rows 1-8 verified.

## Phase 2: Classifier and paging function (V4, V6)

- [x] 2.1 RED: `test/git-data-availability.test.ts` (per-`via` table, line anchoring, forged packed-refs → null, census over both scripts, one emit per marker write, pin faults emit nothing), `test/git-data-availability-real-git.test.ts` (hermetic).
- [x] 2.2 GREEN: `server/git-data-availability.ts` (`classifyGitDataUnavailable(err, via)`, `reportGitDataUnavailable`, rescue event, variant resolver, two directive constants). Guard 1 matrix.

## Phase 3: Rule and lookup (V10)

- [x] 3.1 RED: op-contract test; `--sentry-tag` and `--tag-values` tests.
- [x] 3.2 GREEN: `sentry_alert.git_data_unavailable` (both ops, 180, `value = 0`); `alert-reference.json` via the projection jq; README line; `apps/web-platform/scripts/hash-user-id.ts --sentry-tag`; `scripts/sentry-issue.sh --tag-values`. Guard 2 matrix.

## Phase 4: Wire frame and client (V7, CPO C9)

- [x] 4.1 RED: zod and exhaustiveness tests; `test/chat-surface-workspace-storage-notice.test.tsx`.
- [x] 4.2 GREEN: `lib/types.ts` (two variants, nullable), `lib/ws-zod-schemas.ts`, `lib/ws-client.ts` (arm, conversation filter, `ChatAction`), `lib/chat-state-machine.ts`, `components/chat/chat-surface.tsx` (card, reconnect-strip wording), `components/chat/chat-copy.ts` (verbatim from `approved-copy.md`, two rows).

## Phase 5: Server wiring and directive

- [x] 5.1 RED: `test/workspace-storage-notice-dispatch.test.ts` (ordering after `session_started`, state incl. `null`, live `backup_failed`, census allowlist, section-scoped directive asserts).
- [x] 5.2 GREEN: `server/cc-dispatcher.ts`, `server/agent-runner.ts`, `server/ws-handler.ts`; union-widening sweep.

## Phase 6: Support and docs

- [x] 6.1 Template verbatim from `approved-copy.md` (3a: in-chat recovery line, V5); confirm "end one session the usual way" for the cc runner.
- [x] 6.2 Runbooks: onboarding link; cutover runbook link, corrected "What users see", outage flow, redeploy hold.
- [x] 6.3 New ADR (provisionally ADR-344; re-derive from fresh `origin/main`) via `soleur:architecture create`; ADR-025 Related line.
- [x] 6.4 Art. 30 register check for the marker identifier (L1).
- [x] 6.5 Comments on #11716 and #13890; follow-up issue for non-chat surfaces.

## Phase 7: Verify

- [ ] 7.1 `npx next typegen && npx tsc --noEmit`; targeted vitest files plus `test/ws-protocol.test.ts`, `test/chat-surface-context-reset.test.tsx`, existing `test/git-data-replication*.test.ts` and `test/ensure-workspace-repo*.test.ts`; `bash plugins/soleur/test/c4-count-parity.test.sh`; `bash scripts/sentry-alert-reference-gate.sh`. No full battery.
- [ ] 7.2 Review includes `soleur:engineering:review:user-impact-reviewer` naming the overwrite-on-recovery path.

## Post-merge

- [ ] P.1 `scripts/sentry-alert-live-fidelity.sh` shows the live rule (CPO C3).
- [ ] P.2 B-3 build in prd before #13890's window.
