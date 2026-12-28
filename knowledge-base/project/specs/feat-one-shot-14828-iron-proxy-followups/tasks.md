---
feature: feat-one-shot-14828-iron-proxy-followups
issue: 14828
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-28-fix-iron-proxy-runbook-ruling-and-test-gaps-plan.md
---

# Tasks: iron-proxy follow-ups (#14828)

The exact edits are in the plan, "Exact edits".

## 1. Runbook (required)

- [x] 1.1 Items 1 and 2: the CLO wording in `iron-proxy-rebuild.md` (section 3, case 1, step 4, step 5), and the CLO sentences A to D of 2026-12-28
- [x] 1.2 Run the AC1 check: it prints nothing

## 2. Tests first, then the script

- [x] 2.1 Item 4: the `unclassified` and `placement` rows and `MIN_TESTS=703` (709 after the review); see them fail
- [x] 2.2 Item 4: the new line in `scripts/iron-proxy-build.sh`; see them pass
- [x] 2.3 Item 3: `with.outputs` and the parsed `docker_image` in `iron-proxy-image-pin.test.ts`
- [x] 2.4 Item 10: the stub prints every `GIT_*` name left (after the review: every name with its value)
- [x] 2.5 Item 5: `childEnv()` in both xtrace variants (`cleanEnv()` after the review)

## 3. Texts

- [x] 3.1 Item 7: ADR-207 section 5
- [x] 3.2 Items 8 and 9: the two comments

## 4. Verify

- [x] 4.1 Mutations 3a, 3b, 4a, 4b, 4c, 10a, 10b in a scratch copy, each red
- [x] 4.2 The four suites of the plan's "Test Scenarios", in parallel (about 3 minutes)
- [x] 4.3 `test/eslint-config.test.ts` and `tsc` for the changed test file
- [ ] 4.4 The affected gate, and CI's required `test` check on the pushed head
- [x] 4.5 AC5: only the seven files and `knowledge-base/project/`
- [x] 4.6 Pull request body: `Closes #14828`; `Ref` #14436, #11637, #13946; item 6 needs no change
- [x] 4.7 One comment on #14436: ruling E (the longer path of a never-published candidate) is left for a later runbook edit
