# Tasks: feat-one-shot-13202-13139-review-trailer-gates

Plan: `knowledge-base/project/plans/2026-12-09-fix-review-trailer-completion-floor-and-overlap-preflight-plan.md`
PR: #13820 | Issues: `Closes #13202`, `Closes #13139`, `Ref #12533` (NEVER `Closes #12533`)

## Pre-Work Gate (Lead / CTO)

- [x] Obtain one batched CTO ruling (`soleur:engineering:cto`) on `T1`, `T2`, and `T3` in `knowledge-base/project/specs/feat-one-shot-13202-13139-review-trailer-gates/decision-challenges.md` and replace `pending - assumed` placeholders with `Ruled by CTO agent, 2026-12-09: ...`.
- [x] Verify `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0 (`[PASS]`).

## Issue #13202 — `completion-floor.sh` Review Trailer Range Check (Strict TDD)

- [x] **RED:** In `plugins/soleur/scripts/completion-floor.test.sh`, add fixture repo(s) (remote `origin/main` + zero-remote `main`), `assert_attestation` helper with self-test, and failing tests for:
  - `Reviewed-Coverage:` at `HEAD~1` followed by `review-fix-round:` (`Reviewed-Fix-Round:` only) at `HEAD` (pass)
  - `Reviewed-Coverage:` followed by post-review `chore(kb): archive` commit (pass)
  - detached HEAD on attested branch after fix-round commit (pass)
  - zero-remote repo with resolved `main` + `Reviewed-Coverage:` followed by `review-fix-round:` (pass)
  - negative controls: fix-round only (no `Reviewed-Coverage:`), prose `Reviewed-Coverage:` in commit body, broken final trailer paragraph (`Refs #13202.`), empty `Reviewed-Coverage:` value, `Reviewed-Coverage:` on `origin/main` only, empty range (`HEAD == origin/main`), missing `origin/main` ref (all fail closed with `missing=attestation-trailers`)
  - mutation checks on `$T/mut` copy of `completion-floor.sh` (remote fixture repo so `NO_REMOTE=0`) verifying reverting to `git log -1` or `%B` + `grep -qi` turns the new rows red
- [x] **RED confirm:** Run `bash plugins/soleur/scripts/completion-floor.test.sh` and observe the expected failures before editing `completion-floor.sh`.
- [x] **GREEN (`completion-floor.sh`):** Update `check_review()` in `plugins/soleur/scripts/completion-floor.sh` to verify `BASE_REF^{commit}` and read parsed `Reviewed-Coverage` trailers over `${BASE_REF}..HEAD` per CTO rulings T1 and T2 (fail-closed on unresolvable base or git error). Update `NO_REMOTE` phase handling and comment per CTO ruling T2.
- [x] **GREEN (`completion-floors.ts`):** Update `FLOORS.review` `attestation-trailers` `description` and `remediation` in `plugins/soleur/lib/completion-floors.ts` (keep `id: "attestation-trailers"` unchanged).
- [x] **GREEN (`ship-local-merge-no-remote.test.sh`, if T2 Option A):** Update the ambiguous-base check in `plugins/soleur/test/ship-local-merge-no-remote.test.sh` so `--phase postmerge` proves base-independence and `--phase review` asserts exit 2 `missing=base-unresolved`; ratchet `print_results`.
- [x] **Ratchet & Verify #13202:** Ratchet `MIN_ASSERTIONS` in `plugins/soleur/scripts/completion-floor.test.sh` to the exact measured green count; verify `completion-floor.test.sh` and `ship-local-merge-no-remote.test.sh` pass with 0 failures.

## Issue #13139 — `pr-overlap-preflight.sh` Review-Trailer Generic Subjects (Strict TDD)

- [x] **RED:** In `plugins/soleur/test/pr-overlap-preflight.test.sh`, add fixture repo (`REPO_REV`), `row_review_trailer_generic` (added to `ALL_ROWS`), and Arm 4 `# mut:generic` mutation rows (`M12g`–`M12j`) covering:
  - positive cases (exit 13, no `"same title"`): `review-fix-round: targeted fix-commit round`, custom `review-fix-round: CI-red reduced fix round`, `review: review complete`, `review: 3 finding(s) triaged`, `review: no findings`
  - negative controls (exit 12, `"same title as one of yours"`): real shared `feat:` title alongside a fix-round commit, real shared `review: harden overlap preflight subject filter (P2)` fix commit, extended near-miss `review: review complete with extra fixes (P2)`
  - mutation rows killing drops of `review-fix-round:`, `review complete`, `[0-9]+ finding\(s\) triaged`, and blanket widening to `^review:`
- [x] **RED confirm:** Run `bash plugins/soleur/test/pr-overlap-preflight.test.sh` and observe the expected failures before editing `pr-overlap-preflight.sh`.
- [x] **GREEN (`pr-overlap-preflight.sh`):** Update `def generic:` (`# mut:generic`, single line) and header comment in `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` per CTO ruling T3.
- [x] **GREEN (`pr-overlap.md`):** Update `## What counts as an overlap` item 2 in `plugins/soleur/skills/ship/references/pr-overlap.md` to document the ignored machine-written review trailer subjects.
- [x] **Ratchet & Verify #13139:** Ratchet `print_results` in `plugins/soleur/test/pr-overlap-preflight.test.sh` to the exact measured green count; verify all 4 arms pass with 0 failures.

## Final Verification Gates

- [x] Run `bash plugins/soleur/scripts/lib/shellcheck-polite.sh -S warning` on all four touched bash files and run `bash plugins/soleur/test/shellcheck-polite.test.sh`.
- [x] Run `bash plugins/soleur/test/changed-path-readers.test.sh` and `python3 scripts/fixture-scan.py --rule relative` (confirm baseline counts intact).
- [x] Run `bash plugins/soleur/scripts/token-sweep-preflight.sh --base origin/main` and run every selected suite.
- [x] Run `bash plugins/soleur/scripts/completion-floor.sh --phase work` and verify `status=pass`.
