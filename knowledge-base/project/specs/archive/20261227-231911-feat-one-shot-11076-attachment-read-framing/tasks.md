---
feature: untrusted-content-attachment-read-framing
issue: 11076
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261227-231911-2026-12-27-feat-untrusted-content-attachment-read-framing-plan.md
---

# Tasks: data-only framing for Read of chat attachments

Rulings: `decision-challenges.md` in this folder. Load soleur:typescript-node before writing code.

## 1. Tests first

- [x] 1.1 `apps/web-platform/test/untrusted-content.test.ts`: add the hook's `describe` from plan Phase 2. Include the relative path outside the folder, the unresolvable path inside it, and the throwing getter with an `agent_id`.
- [x] 1.2 `apps/web-platform/test/untrusted-content-wiring.test.ts`: `Read` column in the six-row matrix, registered-hook test with both hashed ids, identity `+ 3`, census rows, single-rewriter test.
- [x] 1.3 Run the two files and see the new cases fail.

## 2. Hook

- [x] 2.1 `server/untrusted-content.ts`: `attachment` source, preamble, threshold, imports, `emitReadFrame`, `createAttachmentReadFramingHook`, header comments.
- [x] 2.2 `server/agent-runner-query-options.ts`: register beside the `gh` entry in the same condition; update both comments (one flag, three hooks).
- [x] 2.3 The two test files, `test/untrusted-content-eval.test.ts` and `test/agent-runner-query-options.test.ts` pass locally; typecheck passes.
- [x] 2.4 Try each Guard Contract mutation once and confirm the named test goes red.

## 3. Records

- [x] 3.1 ADR-287 addendum: scope statement, delivery result, KB reason, document-text result, disposition table, three enablement additions. Do not edit existing ADR text.
- [x] 3.2 `model.c4`: one clause in the API Routes description; run `scripts/regenerate-c4-model.sh`; run `plugins/soleur/test/c4-count-parity.test.sh`, `c4-code-syntax.test.ts` and `c4-render.test.ts`.
- [x] 3.3 Runbook `betterstack-log-query.md`: two or three lines for `untrusted-read-frame`.

## 4. Before merge

- [x] 4.1 Post the comments on #10194, #10195, #12754, #9601 and #11076 (closing comment: "covered, dark" means built and switched off), and edit the two #9601 body lines (plan Phase 4).
- [x] 4.2 PR body: `Closes #11076` only if 4.1 is done, otherwise `Ref #11076`. State that "covered, dark" means built and switched off. No public claim of protection.
- [ ] 4.3 CI's required `test` check passes on the pushed head. Do not run the full suite locally.
