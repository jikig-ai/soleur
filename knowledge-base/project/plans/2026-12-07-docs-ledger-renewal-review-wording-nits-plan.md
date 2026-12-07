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

## Research Insights

**Premise validation (all held):**

- (a) T1 belongs in the note. The note is on the last line of `knowledge-base/project/specs/archive/20261207-070021-feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md` and says "the rationale text after the dash on the T2, T3, T4, T5, T2 follow-up and L5 follow-up rows was written when the rows were reshaped". Reshape commit `413133eb88` also rewrote the T1 row: the old text was `Ruled by CTO agent, 2026-12-06 (T1): reword row 5 …; file #13634 …` and the new text adds `- the fallback file outlives revocation, so the "while valid" limit is false (T1; …)`. So the T1 row also has reshape-era text after the dash, and the note leaves it out.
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
    - Two clauses here are inferred rather than asked for:
      - `ORIG_HEAD` replaces `<merge>`. `git diff --quiet <merge> HEAD` returns 1 whenever any commit follows the merge, which I measured in the scratch repo: `merge-vs-HEAD rc=1`, while `ORIG_HEAD` gave the same tree.
      - The "use the newest merge" clause. Rebasing onto an older merge's `^2` replays main's later commits as branch commits.
    - Both fix commands in the sentence this PR rewrites. Plan review (Kieran) found them, and the scratch repo confirmed them.

## Files to Create

- None. This branch's spec dir also gets `decision-challenges.md`, which records the archive-edit ruling.

## Open Code-Review Overlap

None.

## Scope Check

| Ask | Plan item | Provenance |
|---|---|---|
| (a) add T1 to the reshape-attribution note | archived `decision-challenges.md` note edit | stated |
| (b) fix "renamed or copied" to match the guard | bullet rewording (b) | stated |
| (c) add a concrete `<merge>^2` command | bullet addition (c): the merged-in-side check and `git rebase <merge>^2` | stated |
| (none) | `ORIG_HEAD` replaces `<merge>` in the existing same-tree check | inferred: the existing command returns rc=1 when any commit follows the merge (measured), and the sentence is being rewritten anyway |
| (none) | the "use the newest merge" clause | inferred: an older merge's `^2` replays main's later commits as branch commits |

The ask does not need splitting.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The worst case is that an agent reading the ship CI-diagnosis bullet misreads a rename-guard red after a sync merge and rebases when the hit is a real branch rename. The (c) check exists to prevent that.
- **If this leaks, the user's data / workflow / money is exposed via:** no vector. These are internal docs and hold no data or credentials.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change edits wording in two internal docs and no runtime path, so `aggregate pattern` does not apply.

## Acceptance Criteria

- [ ] AC1: `grep -c 'on the T1, T2, T3, T4, T5, T2 follow-up and L5 follow-up rows' <archived decision-challenges.md>` = 1, and `git diff --stat origin/main...HEAD -- <archived decision-challenges.md>` reports `1 file changed, 1 insertion(+), 1 deletion(-)`.
- [ ] AC2: in `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, `grep -c 'renamed or copied'` = 0 (the baseline is 1, so this check can fail) and `grep -c 'only added shows as a copy'` = 1.
- [ ] AC3: the same file has a count of 1 for each of `<merge>^1..<merge>^2 -- <path>`, `git diff --quiet <merge>^2 <merge> -- <path>`, `git rebase <merge>^2` and `git diff --quiet ORIG_HEAD HEAD`. Its count for `git diff --quiet <merge> HEAD` is 0. The guard-flags command `--find-renames=5% --find-copies=5% --name-status --pretty=format: <merge>` is unchanged.
- [ ] AC4: `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` prints `[PASS]` for this branch's `decision-challenges.md`.
- [ ] AC5: `git diff --name-only origin/main...HEAD` lists only the two edited files plus this plan and the files under `knowledge-base/project/specs/feat-one-shot-ledger-renewal-doc-nits/`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an internal docs wording change.

## Test Scenarios

- Run markdownlint on `ci-run-diagnosis.md`, using the repo's pre-commit config.
- AC1 to AC5 above.

## Sharp Edges

- A `git log` limited to one path cannot show `R` or `C`, because it hides the source. Do not write "status R/C" into the bullet; the guard's own command, without a pathspec, is the one that shows `R`/`C`.
- Editing a file under `specs/archive/` was ruled technical. The ruling is in this branch's `decision-challenges.md`, and the edit touches only the trailing note, not a delegation row that `technical-ruling-gate.sh` shape-checks.
