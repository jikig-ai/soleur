---
title: "docs: close the three P3 wording nits left open by the #13621 verification pass"
type: docs
date: 2026-12-07
slug: docs-ledger-renewal-review-wording-nits
branch: feat-one-shot-ledger-renewal-doc-nits
lane: single-domain
---

# docs: close the three P3 wording nits left open by the #13621 verification pass

PR #13621 (merge `bb0a2dbee5`) review-evidence comment: "The verification pass confirmed every fix and left 3 P3 wording nits open under the round cap: T1 is missing from the reshape-attribution note, the bullet says 'renamed or copied', and the bullet gives no `<merge>^2` command." This PR fixes those three wording problems in two docs. It adds no code, workflow or infra.

## Enhancement Summary

**Deepened on:** 2026-12-07

**Scope of the pass.** This deepen pass ran deepen-plan's mechanical halts and quality checks itself. It skipped the per-section, skill and all-agent fan-out, which is out of proportion for a 2-line wording change in two docs. The plan-review panel (DHH, Kieran, code-simplicity) had already read the plan, and two of those seats checked the git semantics in scratch repos.

**Gates:**

| Gate | Result |
|---|---|
| 4.6 User-Brand Impact | pass |
| 4.7 Observability | added, because a `.md` under `plugins/*/skills/` is not exempt; the probe verb gate exits 0 |
| 4.8 PAT | no hits |
| 4.9 / 4.10 / 4.11 / 4.13 | not triggered |
| 4.12 Scope Check | rewritten to the canonical three-subsection schema |

**Changes from plan review:**

1. A one-path `git log` hides the rename or copy source, so the plan no longer claims the merged-in-side check shows `R`/`C` status.
2. Empty output now means "merge resolution introduced it".
3. Added the content check `git diff --quiet <merge>^2 <merge> -- <path>`.
4. The existing `git diff --quiet <merge> HEAD` was wrong whenever a commit followed the merge (measured rc=1), so it is replaced by `ORIG_HEAD HEAD` (itself replaced in e49f24501c, 2026-12-07, by a recorded `<pre>` SHA: ORIG_HEAD is stale when the rebase never ran).
5. Added the "use the newest merge" clause.
6. Every AC is now a command with a count.
7. The archive-edit fork was ruled by the CTO agent (edit in place), and the ruling is recorded in this branch's `decision-challenges.md`.

**Attribution checks:**

- `bb0a2dbee5` is on main, and #13621 is MERGED.
- `413133eb88` and `3961a0d717` are #13621 PR-branch commits. They are not ancestors of main but are present locally.
- #13374 is OPEN and touches a different archived file.

## Research Insights

**Premise validation (all held):**

- (a) T1 belongs in the note. The note is on the last line of `knowledge-base/project/specs/archive/20261207-070021-feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md` and says "the rationale text after the dash on the T2, T3, T4, T5, T2 follow-up and L5 follow-up rows was written when the rows were reshaped". Reshape commit `413133eb88` also rewrote the T1 row. That commit is on the #13621 PR branch; it reached main squashed into `bb0a2dbee5`. `git merge-base --is-ancestor 413133eb88 origin/main` returns false, and `git cat-file -t 413133eb88` gives `commit`. In that commit the old text was `Ruled by CTO agent, 2026-12-06 (T1): reword row 5 …; file #13634 …` and the new text adds `- the fallback file outlives revocation, so the "while valid" limit is false (T1; …)`. So the T1 row also has reshape-era text after the dash, and the note leaves it out.
- (b) "renamed or copied" says more than happened. The learning `knowledge-base/project/learnings/2026-12-07-syncing-main-by-merge-reddened-the-rename-guard-and-my-ticked-acs-went-stale.md` records that main had only **added** the two files that hit: `references/collision-gate.md` and one other. The guard's 5% copy detection read them as copies of `one-shot/SKILL.md` and `postmerge/SKILL.md`, which the same diff modified. I reproduced this in a scratch repo. Main modified `a.txt` and added `references/d.md`. On main's side, `git log --name-status <merge>^1..<merge>^2 -- references/d.md` shows `A`. The guard's flags on the merge (`--diff-merges=first-parent --diff-filter=RC --find-renames=5% --find-copies=5%`, from `apps/web-platform/scripts/rename-guard.sh` around the `MUT:renamethresh` marker) report `C028 a.txt references/d.md`. The guard's comment block says the same thing: "with copy detection on, the same laundering shows up as C (copy)".
- (c) What `<merge>^2` is. Ship syncs with `git merge origin/main --no-edit` on the PR branch (`plugins/soleur/scripts/sync-pr-behind.sh`, the `rc=0; out="$(git merge origin/main --no-edit` line). So `^1` is the branch tip and `^2` is the `origin/main` commit that was merged in. In the scratch repo I checked `^1=feat1 | ^2=main adds c.md`. After `git rebase -q <merge>^2`, `git diff --quiet <merge> HEAD` returned 0 and `git log --merges <merge>^2..HEAD` was empty. <!-- verified: 2026-12-07 source: local git, scratch repo -->
- Overlap: no open `code-review` issue names either file. Open PR #13374 matched the search but touches a different archived `decision-challenges.md`.

**Property list:**

1. The archived note names every row whose rationale the reshape wrote: T1, T2, T3, T4, T5, T2 follow-up and L5 follow-up.
2. The bullet describes the guard's hits as what git's 5% detection pairs, not as files main renamed or copied.
3. The bullet gives a command that shows each hit on the merged-in (`<merge>^2`) side, and it names `<merge>^2` as the rebase target.

**Cut list:** none. The ask names no new mechanism.

## Files to Edit

- `knowledge-base/project/specs/archive/20261207-070021-feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md`: in the final `Note (2026-12-07):` line, change `on the T2, T3, T4, T5, T2 follow-up and L5 follow-up rows` to `on the T1, T2, T3, T4, T5, T2 follow-up and L5 follow-up rows`. Change nothing else, and touch no table row.
- `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`: edit the bullet that starts `**A \`secret-guards\` red at the rename guard right after syncing \`main\` by MERGE**`.
  - (b) Replace `so a merge's first-parent diff carries every file \`main\` renamed or copied into an allowlisted path since the branch point` with: `so a merge's first-parent diff carries every file \`main\` brought into an allowlisted path since the branch point that 5% rename/copy detection pairs with a source, and a file \`main\` only added shows as a copy (\`C\`) of a file the same diff modified`.
  - (c) Replace `If every hit is main's own, rebase onto the same \`origin/main\` commit the merge used, confirm \`git diff --quiet <merge> HEAD\` (same tree), and force-push with a lease.` with: `Check each hit on the merged-in side: \`git log --oneline --name-status <merge>^1..<merge>^2 -- <path>\` names the \`main\` commit that created the path (status \`A\`, even for a rename on \`main\`, because a one-path log hides the source), and \`git diff --quiet <merge>^2 <merge> -- <path>\` confirms the merge kept main's content. Empty log output means the merge resolution introduced the path, which is a real finding. If every hit is main's own, rebase onto the main commit the merge used: \`git rebase <merge>^2\`. When several merges are listed, use the newest, which is the first line. Then confirm \`git diff --quiet ORIG_HEAD HEAD\` (same tree) and force-push with a lease.`
    - Superseded at review (ad1199509c, cb829f6846, e49f24501c and the full-panel fix), 2026-12-07: the replacement texts in (b) and (c) were the first draft. The shipped bullet is the five-step procedure that AC2 and the rewritten AC3 pin.
    - Two clauses here are inferred rather than asked for:
      - `ORIG_HEAD` replaces `<merge>`. `git diff --quiet <merge> HEAD` returns 1 whenever any commit follows the merge, which I measured in the scratch repo: `merge-vs-HEAD rc=1`, while `ORIG_HEAD` gave the same tree.
      - The "use the newest merge" clause. Rebasing onto an older merge's `^2` replays main's later commits as branch commits.
    - Both fix commands in the sentence this PR rewrites. Plan review (Kieran) found them, and the scratch repo confirmed them.

## Files to Create

- None. This branch's spec dir also gets `decision-challenges.md`, which records the archive-edit ruling.

## Open Code-Review Overlap

None.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The reshape-attribution note in … decision-challenges.md … omits ruling T1 from the list of rulings it attributes — add T1." | Files to Edit: archived `decision-challenges.md` note edit | mapped |
| 2 | "The rename-guard diagnosis bullet in plugins/soleur/skills/ship/references/ci-run-diagnosis.md says \"renamed or copied\" — fix the wording so it matches what the guard actually detects (check the guard's own flags)." | Files to Edit: bullet edit (b) | mapped |
| 3 | "That same ci-run-diagnosis.md bullet gives no `<merge>^2` command for inspecting the merged-in side of ship's sync merge — add the concrete command." | Files to Edit: bullet edit (c), the merged-in-side check and `git rebase <merge>^2` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Add "T1, " to the archived note | "add T1" | asked |
| Rewording (b) | "fix the wording so it matches what the guard actually detects" | asked |
| `<merge>^1..<merge>^2 -- <path>` check and `<merge>^2 <merge> -- <path>` content check | "add the concrete command" for "inspecting the merged-in side" | asked |
| `git rebase <merge>^2` | "no `<merge>^2` command" | asked |
| `ORIG_HEAD` replaces `<merge>` in the existing same-tree check | — | inferred. Justification: the existing `git diff --quiet <merge> HEAD` returns rc=1 whenever any commit follows the merge (measured in the scratch repo), and it sits in the sentence that (c) rewrites. Leaving it would ship a known-wrong command next to the new one. |
| The "use the newest merge" clause | — | inferred. Justification: with several sync merges, rebasing onto an older merge's `^2` replays main's later commits as branch commits. This is a safety limit on the command (c) adds. |

### Split Assessment

- Subsystems touched: 2. `knowledge-base/project/specs/` (archive) and `plugins/soleur/skills/ship/`.
- Planned files: 2. Estimated changed lines: 2.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The worst case is that an agent reading the ship CI-diagnosis bullet takes a rename-guard hit introduced by the merge's own conflict resolution to be main's, then rebases past a real finding. The (c) check exists to prevent that. A branch-side rename does not appear among the merge commit's hits: the guard flags it on the branch commit.
- **If this leaks, the user's data / workflow / money is exposed via:** no vector. These are internal docs and hold no data or credentials.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change edits wording in two internal docs and no runtime path, so `aggregate pattern` does not apply.

## Observability

The deepen-plan Phase 4.7 trigger applies because a `.md` under `plugins/*/skills/` is not exempt. Nothing here runs: the edited bullet is instruction text that ship agents read when diagnosing a `secret-guards` red.

```yaml
liveness_signal:
  what: the rewritten bullet in plugins/soleur/skills/ship/references/ci-run-diagnosis.md, read by ship agents during CI-run diagnosis
  cadence: per ship run that diagnoses a secret-guards red after a sync merge
  alert_target: the PR's required secret-guards check, which stays red if the procedure is wrong
  configured_in: plugins/soleur/skills/ship/references/ci-run-diagnosis.md (rename-guard merge bullet)
error_reporting:
  destination: GitHub required-check status on the PR (secret-guards / rename-guard.sh exit code)
  fail_loud: rename-guard.sh prints its rename-pair error and exits non-zero; a wrong rebase target makes git cherry origin/main HEAD print a '-' line (amended after the full panel, 2026-12-07: the is-ancestor check reused the pasted SHA and could not fail)
failure_modes:
  - mode: an agent rebases past a hit that the merge resolution introduced
    detection: the merged-in-side log check prints nothing for that path, which the bullet defines as a real finding
    alert_route: secret-guards stays red on the PR after the rebase
  - mode: an agent rebases onto an older merge's ^2 when there are several merges
    detection: git cherry origin/main HEAD prints a '-' line for each replayed main commit (the tree check still passes here, measured at review 2026-12-07; the earlier is-ancestor detection was replaced after the full panel because it reused the pasted SHA)
    alert_route: the bullet's step 5 requires both checks before the force-push
logs:
  where: git history of ci-run-diagnosis.md and the PR's check-run logs
  retention: git history is permanent; GitHub Actions logs are kept 90 days
discoverability_test:
  command: grep -c -F 'git diff --quiet <pre> HEAD' plugins/soleur/skills/ship/references/ci-run-diagnosis.md # amended in e49f24501c, 2026-12-07: <pre> replaced ORIG_HEAD
  expected_output: "1"
```

## Acceptance Criteria

- [x] AC1: `grep -c 'on the T1, T2, T3, T4, T5, T2 follow-up and L5 follow-up rows' <archived decision-challenges.md>` = 1, and `git diff --stat origin/main...HEAD -- <archived decision-challenges.md>` reports `1 file changed, 1 insertion(+), 1 deletion(-)`.
- [x] AC2: in `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, `grep -c 'renamed or copied'` = 0 (the baseline is 1, so this check can fail) and `` grep -cF 'shows as a copy (`C`) only when' `` = 1 (amended at review, 2026-12-07: the reviewers measured that a file `main` adds is a `C` hit only when it is at least 5% similar to a file the same diff changed).
- [x] AC3 (rewritten after the full panel, 2026-12-07; every earlier AC3 count and amendment is superseded by this text): in `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, `grep -cF` gives 1 for each of `git log --first-parent --merges --format=%H origin/main..HEAD`, `git rev-list --first-parent origin/main | grep -qxF`, `--format='commit %H %s' origin/main..HEAD`, `<merge>^1..<merge>^2 -- <path>`, `git diff --quiet <merge>^2 <merge> -- <path>`, `git rebase --no-autostash <newest>^2`, `git diff --quiet <pre> HEAD`, `git cherry origin/main HEAD`, `--force-with-lease=<branch>:<pre>` and `--jq .headSha`; and 0 for each of `git diff --quiet <merge> HEAD`, `git rebase <merge>^2`, `git diff --quiet ORIG_HEAD HEAD`, `$newest`, `diff-tree -r`, `git merge-base --is-ancestor <merge>^2 origin/main` and `git merge-base --is-ancestor <newest>^2 HEAD`.
- [x] AC4: `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` prints `[PASS]` for this branch's `decision-challenges.md`.
- [x] AC5: `git diff --name-only origin/main...HEAD` lists only the two edited files plus this plan and the files under `knowledge-base/project/specs/feat-one-shot-ledger-renewal-doc-nits/`. Amended at review, 2026-12-07: plus `knowledge-base/engineering/operations/secret-scanning.md` and the two 2026-09 learnings that still prescribed the override label for this case, each given a pointer to the bullet. Amended in cb829f6846, 2026-12-07: plus a third 2026-09 learning (`2026-09-19-i-classified-nineteen-failing-files-from-the-first-one-i-read.md`) and the 2026-12-07 sync-by-merge learning, each given a pointer to the bullet. Amended in e49f24501c, 2026-12-07: plus three more learnings that recorded the `Rename-Allowed-By:` trailer as the recovery for this case (`2026-09-26-trailer-key-must-sit-in-the-last-contiguous-trailer-block.md`, `2026-09-18-every-instrument-i-built-to-check-the-guards-needed-checking.md`, `security-issues/2026-09-28-every-grammar-rule-my-lexer-skipped-was-a-bypass-and-my-oracle-explained-its-own-flips.md`), each given a pointer to the bullet. Amended at ship, 2026-12-07: plus this branch's compound learning (`knowledge-base/project/learnings/workflow-issues/affected-gate-run-outside-ship-recipe-under-contention-TestAll-20261207.md`) and the bullet it routed into `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an internal docs wording change.

## Test Scenarios

- Run markdownlint on `ci-run-diagnosis.md`, using the repo's pre-commit config.
- AC1 to AC5 above.

## Sharp Edges

- A `git log` limited to one path cannot show `R` or `C`, because it hides the source. Do not write "status R/C" into the bullet; the guard's own command, without a pathspec, is the one that shows `R`/`C`.
- Editing a file under `specs/archive/` was ruled technical. The ruling is in this branch's `decision-challenges.md`, and the edit touches only the trailing note, not a delegation row that `technical-ruling-gate.sh` shape-checks.
