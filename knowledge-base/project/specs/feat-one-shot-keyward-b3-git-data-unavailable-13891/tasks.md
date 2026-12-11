---
plan: knowledge-base/project/plans/2026-12-11-feat-git-data-unavailable-state-and-tester-template-plan.md
issue: 13891
lane: cross-domain
---

# Tasks: keyward slice B-3 (#13891)

Lane: `cross-domain` (default; no `spec.md` carries a lane for this branch). Approved copy and tester template text:
`approved-copy.md` in this directory. Wireframes: `knowledge-base/product/design/chat/git-data-unavailable-notice.pen`.

## Phase 0: Setup

- [ ] 0.1 Load `soleur:typescript-node`, `soleur:nextjs-react`, `soleur:ai-elements`; read the `.pen` screenshots.

## Phase 1: Data safety (CPO C1, CTO U1) — first, separately reviewable

- [ ] 1.1 RED: `apps/web-platform/test/git-data-replication-overlay-check.test.ts` (real git, `file://` store: ahead, diverged, fast-forward; marker + failed fetch skips main push; crash after marker write; pre-outage tip still referenced).
- [ ] 1.2 GREEN: overlay marker (write before `fetchFromGitData`, clear on clean outcomes) in `server/ensure-workspace-repo.ts`; pre-push check, `overlay_check_failed` outcome, backup marker in `server/git-data-replication.ts`.
- [ ] 1.3 Guard 3 mutation matrix rows 1–7 verified.

## Phase 2: Classifier, record, variants

- [ ] 2.1 RED: `test/git-data-availability.test.ts`, `test/git-data-availability-real-git.test.ts`.
- [ ] 2.2 GREEN: `server/git-data-availability.ts` (classifier, markers, record with spell id, `resolveStorageNoticeVariant`, message-path emit with `user_id_hash`).
- [ ] 2.3 Guard 1 mutation matrix verified.

## Phase 3: Paging

- [ ] 3.1 RED: `test/sentry-git-data-unavailable-alert-op-contract.test.ts`.
- [ ] 3.2 GREEN: `sentry_alert.git_data_unavailable` in `infra/sentry/issue-alerts.tf` (description links the template); regenerate `alert-reference.json` via `REGEN_CMD`; README line.
- [ ] 3.3 Guard 2 mutation matrix verified.

## Phase 4: Wire frame and client

- [ ] 4.1 RED: zod and exhaustiveness tests; `test/chat-surface-workspace-storage-notice.test.tsx` (exact strings, banned words, `role="status"`, `streamState` unchanged mid-stream, conversation filter, no duplicates).
- [ ] 4.2 GREEN: `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/ws-client.ts` (own arm, conversation filter), `lib/chat-state-machine.ts`, `components/chat/chat-surface.tsx`, `components/chat/chat-copy.ts` (copy verbatim from `approved-copy.md`).

## Phase 5: Server wiring and agent directive

- [ ] 5.1 RED: `test/workspace-storage-notice-dispatch.test.ts` (variants, re-send, live session end with open socket, one per spell, closed socket then next session, flag off, success, excluded classes, directive, erasure and reap, census).
- [ ] 5.2 GREEN: `server/cc-dispatcher.ts`, `server/agent-runner.ts`, `server/ws-handler.ts`; union-widening sweep (three patterns).

## Phase 6: Support and docs

- [ ] 6.1 `knowledge-base/support/templates/git-data-unavailable-tester-message.md` verbatim from `approved-copy.md`; confirm what "end one session the usual way" means for the cc runner.
- [ ] 6.2 Runbooks: `alpha-tester-onboarding.md` link; `git-data-luks-cutover-5274.md` link, corrected "## What users see", redeploy hold.
- [ ] 6.3 ADR-025 one-line Decision edit.
- [ ] 6.4 Comment on #11716 and #13890; file the non-chat-surfaces follow-up issue with re-evaluation criteria.

## Phase 7: Verify

- [ ] 7.1 `npx next typegen && npx tsc --noEmit` in `apps/web-platform`; targeted vitest files plus `test/ws-protocol.test.ts`, `test/chat-surface-context-reset.test.tsx`, existing `test/git-data-replication*.test.ts`; `bash plugins/soleur/test/c4-count-parity.test.sh`. No full battery on the shared host.
- [ ] 7.2 Review includes `soleur:engineering:review:user-impact-reviewer` naming the overwrite-on-recovery path.

## Post-merge

- [ ] P.1 `scripts/sentry-alert-live-fidelity.sh` shows the live rule (CPO C3).
- [ ] P.2 B-3 build in prd before #13890's window.
