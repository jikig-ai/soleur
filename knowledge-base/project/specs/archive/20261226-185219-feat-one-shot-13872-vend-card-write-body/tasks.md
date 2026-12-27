---
title: "Tasks: show the body of a GitHub write on the credential broker's approval card"
lane: cross-domain
issue: 13872
branch: feat-one-shot-13872-vend-card-write-body
plan: knowledge-base/project/plans/archive/20261226-185219-2026-12-26-feat-credential-broker-vend-card-write-body-plan.md
---

# Tasks: vend card write body (#13872)

The plan is the source; each task names its section. Rulings are in `decision-challenges.md`; the later row wins. No migration, no flag change, no production write other than the merge, and no edit under `.github/`, `plugins/` or `docs/legal/`.

## 1. Setup (Phase 0)

- [x] 1.1 Repeat the collision check for #13872 and read the file list of draft #14745.
- [x] 1.2 Re-read every file in "Files to Edit".
- [x] 1.3 Post one comment on #13618: the new keys, the now-unused `helper.body`, and that #13872 blocks flag-on until it merges (C4, C6).

## 2. Failing tests (Phase 1)

- [x] 2.1 `vend-rest-body.test.ts`: literal byte fixtures for the "What the Owner sees" and "Refusals" tables, the cap and cap plus one, multi-byte text at the cap, worst-case timing.
- [x] 2.2 `test/helpers/vend-rest-fixture.ts`, then the named rule tests, each at the entry point that isolates its rule (T16, Phase 1).
- [x] 2.3 `canonical-vend.test.ts`: `body` required on `rest`, refused on `git-push`; must-refuse endpoint tests keep their names, use a valid body for their endpoint; path and method rows assert `isVendRestEndpoint(...) === false`; a tampered stored row is re-signed.
- [x] 2.4 `vend-view-completeness.test.tsx`: each member changed alone changes the `VendBody` region; pinned member count.
- [x] 2.5 Confirm these fail for the expected reason before any product code.

## 3. Core implementation

- [x] 3.1 Binding (Phase 2)
  - [x] 3.1.1 `server/approval/vend-rest-body.ts` as a leaf: cap, member tables, `isStorable`, decode, parse, with the exact regex of T30.
  - [x] 3.1.2 `canonical.ts`: `body` field and one short-circuiting refinement.
  - [x] 3.1.3 `classify.ts` (content type of T27 included) and `intercept.ts` step 3; the two subreasons in `vend-audit-keys.ts` and `protocol.ts`; the two agent texts.
  - [x] 3.1.4 Valid REST bodies in every fixture; conformance rows as ruled in L10, frozen verdict file untouched.
  - [x] 3.1.5 Leaf pins: `dark-boundary`, `transport-boundary`, `hook-closure` (28 to 29).
  - [x] 3.1.6 Drive the eleven Guard 1 mutations red once; run the live G1-CV and G1-VC rows and those anchored in `reattach.ts`; record in `session-state.md`.
- [x] 3.2 Card (Phase 3)
  - [x] 3.2.1 `render.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts`: `vend.body = { endpoint, entries }`.
  - [x] 3.2.2 `lib/approval-copy.ts`: new keys only.
  - [x] 3.2.3 `approval-request-card.tsx`: `VendBody`, the bounded box and its size line, the guard for missing content.
  - [x] 3.2.4 `INVISIBLE_RE` (T25) and the per-row catch in `reattach.ts` (T28), each test first.
  - [x] 3.2.5 Card tests on the chat and landing layouts, tool-call cards unchanged, the P8 combinations; the browser check at 390 px and desktop; compare screenshots with the wireframe.

## 4. Testing (Phase 4)

- [x] 4.1 `vend-body-no-leak.test.ts` with its positive control; drive the five Guard 2 mutations red once.
- [x] 4.2 Sweep and account erasure on a row that holds a body.
- [x] 4.3 `enrichApprovalInboxRows` with 100 worst-case rows: record the figure; over 250 ms adds an item to #13946.

## 5. Records (Phase 5)

- [x] 5.1 DPIA memo section and markers, notice `b11-v2` with `B11_NOTICE_VERSION` and its pin test, LIA note, PA-43, posture rows (L6, L11).
- [x] 5.2 Match every `b11-v1` hit to L11.
- [x] 5.3 ADR-309 and ADR-325 addenda; C4 edits, regenerated model, both C4 tests.
- [x] 5.4 Copy deck rows, alert runbook lines, wireframe and screenshots moved to `knowledge-base/product/design/approvals/`.

## 6. Gates (Phase 6)

- [ ] 6.1 The affected gate, the pre-ready checks, the ratchet lane and any workflow-consumer suites it selects; CI's required `test` check on the pushed head. *(CI half: the run on the merged head is recorded in the PR body, because a push to tick this box would cancel it.)*
- [ ] 6.2 `egress-chain-measure.yml` green on the reviewed head. *(CI half: the run on the merged head is recorded in the PR body, because a push to tick this box would cancel it.)*
- [x] 6.3 CLO attestation on the reviewed head.
- [x] 6.4 Read-only flag check: 0 in dev and prd, zero overrides.
- [x] 6.5 Add the pre-flag-on items to #13946 (T15, T16, T20, T29 with P11 as a blocker, L10, L11, L12, and T22 if it applies).
- [x] 6.6 Write the evidence to `session-state.md` for the PR body (AC15).
