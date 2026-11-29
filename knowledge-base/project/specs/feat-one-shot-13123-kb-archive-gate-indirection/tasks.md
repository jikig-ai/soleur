---
branch: feat-one-shot-13123-kb-archive-gate-indirection
issue: 13123
lane: single-domain
plan: knowledge-base/project/plans/2026-11-29-fix-one-shot-13123-kb-archive-gate-indirection-plan.md
---

# Tasks: kb-archive member step of guards-ruleset (#13123)

## 1. RED

- [x] 1.1 Write `scripts/ci-kb-archive-gate.test.sh` groups A, A2, B to H (stubbed `gh`, synthesized git remotes, `assert_fixture_dir`, instrument self-test, literal floor)
- [x] 1.2 Run it and record RED (script absent)

## 2. GREEN

- [x] 2.1 Write `scripts/ci-kb-archive-gate.sh` per plan Phase 2 (`--ignore-submodules=none`, `refs/remotes/origin/main`, merge_group self-compare arm, per-event label text, count-only annotations)
- [x] 2.2 Groups A to E, G and H green; `shellcheck` and the trace-refusal lint clean

## 3. Wiring and registration

- [x] 3.1 `ci.yml`: job `permissions`, step after `cve-safe-status`, member row, comment lists and the now-false comment sentences
- [x] 3.2 Group F green; `scripts/lint-umbrella-aggregate.sh` green
- [x] 3.3 `scripts/required-checks.txt` comment disposition (context lines byte-identical)
- [x] 3.4 `scripts/test-all.sh` row, affected-paths array, `python3 scripts/regenerate-shard-manifest.py --incremental --write`, `.github/CODEOWNERS`
- [x] 3.5 Hook header: three Phase 5.8 sentences, env-hatch note, residuals including the gitlink and short-ref holes (comments only)
- [x] 3.6 Delete `scripts/followthroughs/kb-archive-gate-indirection-13112.sh`
- [x] 3.7 `bash scripts/lint-orphan-test-suites.sh` and the AC4 suites green, including `changed-path-readers` and `test-affected-kb-consumers`, with no `plugins/soleur/` baseline edit

## 4. ADR and learning

- [x] 4.1 ADR-032 addendum with the residuals
- [x] 4.2 Learning `knowledge-base/project/learnings/workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md`; re-read every run and health value with a timestamp first (attempt 2 of run 46202944974 deployed)

## 5. Ship

- [ ] 5.1 Review, QA, compound
- [ ] 5.2 Archive own plan and spec dir before marking ready
- [ ] 5.3 Create label `kb-archive-exempt`; PR body `Closes #13123` and `## Changelog`
- [ ] 5.4 Re-read the deploy facts, confirm no `RELEASE_PATH_FILTER` match, land through the merge queue
- [ ] 5.5 Read-only post-merge check, remove `follow-through` from #13123, comment on #12686
