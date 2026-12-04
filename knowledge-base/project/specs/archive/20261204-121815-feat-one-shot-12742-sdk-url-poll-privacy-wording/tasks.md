# Tasks: feat-one-shot-12742-sdk-url-poll-privacy-wording

Plan: `knowledge-base/project/plans/2026-12-04-docs-legal-scheduler-link-tls-wording-plan.md` (#12742 item 7, PR #13531).
Rulings: `decision-challenges.md`. Drafted bytes: `clo-drafts.py`. Apply/verify: `clo-check.py`.
Never dispatch `inngest-host-replace`, `inngest-host`, `cutover-inngest.yml` (any op) or any production-mutating workflow. Do not touch `.mcp.json` in the bare root.

## Phase 1 — Setup

- [x] 1.1 `git fetch origin main && git rebase origin/main`
- [x] 1.2 Decide the merge day (UTC) used as `--date` everywhere below (2026-12-04)

## Phase 2 — Core implementation

- [x] 2.1 `python3 -I knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/clo-check.py --date <day>` prints ALL OK
- [x] 2.2 Same with `--apply` (writes 8 target files + `legal-doc-shas.ts`); commit
- [x] 2.3 Insert the Phase 2 ADR-294 note after the 2026-11-17 Superseded paragraph; commit
- [x] 2.4 Check `main`/#12742 for the #13203 session's row-6 edit and web-1 Rejected-origin read; if absent, post the #13203 comment that assigns both owed steps to the #13203 session (before merge); record its URL (posted: https://github.com/jikig-ai/soleur/issues/13203#issuecomment-7407002661)
- [x] 2.5 (reused #13535, filed 2026-12-04T08:36Z by the #13203 session with the same scope; no duplicate filed) File the dispatch-order preflight issue (separate issue, CLO R2; `--milestone "Post-MVP / Later" --label domain/engineering --label type/chore --label priority/p2-medium`); link it from #13203

## Phase 3 — Testing and legal read

- [x] 3.1 Run the plan's Phase 4 block (SHA guard, 3 vitest files, encryption lints, register lint, drift ratchet, markdown lint) and `clo-check.py --date <day> --verify-applied`
- [ ] 3.2 CLO pre-merge read (Phase 5): spawn `soleur:legal:clo` ("do NOT use AskUserQuestion") on the final diff; it writes `knowledge-base/legal/audits/2026-12-counsel-review-12742.md` (DISCHARGED/BLOCKED); BLOCKED fixes go into `clo-drafts.py`, re-apply, re-read
- [ ] 3.3 Before merge: rebase, re-run 2.1-2.2 and 3.1; new CLO read only if the diff changed outside dates, the `Previous:` tail and the SHA literals
- [ ] 3.4 PR body: `Closes #12742`, #13203 comment URL, preflight issue number, item 9 done in PR #12876
