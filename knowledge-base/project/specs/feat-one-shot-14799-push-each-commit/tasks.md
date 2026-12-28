# Tasks: push after each commit

Plan: `knowledge-base/project/plans/2026-12-28-feat-work-push-after-each-commit-plan.md`. Ref #14799, never a closing keyword.

## 1. Failing tests

- [x] 1.1 Create `plugins/soleur/test/push-after-commit.test.sh` for Guards 1 and 2 (local bare remote, constructed git environment, stub scan plus one run of the real scan without gitleaks)
- [x] 1.2 Add the Guard 3 rows to `plugins/soleur/scripts/affected-tests.test.sh`, extending row D8 for `--base`
- [x] 1.3 See both suites fail for the right reason

## 2. Script

- [x] 2.1 Create `plugins/soleur/skills/work/scripts/push-after-commit.sh` (skips, one question to the remote, scan, push, diverged remote)

## 3. `plugins/soleur/skills/work/SKILL.md`

- [x] 3.1 Insert the step 3 bullet from the plan
- [x] 3.2 Replace the Phase 4 Entry-Guard with the plan's text
- [x] 3.3 Check the size (at most 359,176 bytes) and that no other section changed

## 4. The two assumptions elsewhere

- [x] 4.1 `affected_resolve_base` in `plugins/soleur/scripts/affected-tests.sh`: ignore the branch's own remote copy in both places; update the comment
- [x] 4.2 `ci_cycles` clause in `plugins/soleur/scripts/pipeline-tally.sh`
- [x] 4.3 `python3 scripts/regenerate-shard-manifest.py --incremental --write`

## 5. Verify

- [x] 5.1 Apply every mutation once on a copy and see its suite fail
- [x] 5.2 Use the new step on this branch and compare the printed SHA with `git ls-remote` (AC6)
- [ ] 5.3 PR body: `Ref #14799`, the plain-words paragraph for the owner, a `## Changelog` section
