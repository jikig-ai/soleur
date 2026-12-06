---
name: archive-kb
description: "This skill should be used when archiving completed knowledge-base artifacts (brainstorms, plans, specs) to their archive/ subdirectories with timestamp prefixes and git history preservation."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# Archive Knowledge-Base Artifacts

Archive brainstorms, plans, and spec directories for a completed feature branch.
The script generates timestamps internally and uses `git mv` to preserve history.

> **Superseded in part (ADR-174, #7399).** Archival's only real benefit was removing
> rows from `knowledge-base/INDEX.md`, and that is now done at index-generation time:
> inside a spec directory only `spec.md` and `tasks.md` are indexed. A spec directory
> is live working state until `ship` Phase 6 step 2.5 reads `decision-challenges.md`
> from it (ADR-084 §5) — an earlier gate that forced archival before merge was built
> and reverted for that ordering reason. The constraint was ordering, not gating:
> ship `## Phase 6.45: KB Artifact Archival` runs after the last live-path reads, and
> the `ship-kb-archive-gate.sh` hook denies only a merge that would land live paths.
>
> Retiring its spec/plan discovery paths is tracked by **#7400**. Discovery is now
> three axes: the slug match (below) UNIONED with the branch diff — files added or
> modified on the branch under `knowledge-base/project/{plans,brainstorms,specs}`
> are this feature's artifacts by commit provenance, so a topic-named plan
> (`2026-10-08-...-plan.md` never matches the slug glob) and a non-`feat-*` spec
> dir are both found — UNIONED with untracked `??` paths under the same roots
> (the only class the branch diff can never see; an uncommitted spec dir
> collapses to `specs/<dir>` and a lone root-level file does not fire).
> The partial-run WARNING stays: it fires when exactly one
> class is found and the other is silent.
>
> **ship integration:** `ship` Phase 6.45 (KB Artifact Archival) invokes this
> script after its last live-artifact reads (decision-challenges render, `##
> Operator Holds`) and the `git mv` rides the feature PR — archival is part of
> ship, not a follow-up. The `ship-kb-archive-gate.sh` PreToolUse hook denies a
> `gh pr merge` while live additions remain under the three KB roots.
>
> Measured (kb-archive-gate, 2026-10-12): `--dry-run` on the feature worktree
> lists `plans/2026-10-12-feat-kb-archive-gate-plan.md` and `specs/kb-archive-gate`
> — and nothing under `learnings/`, which is never archived.

## Usage

Run the archive script from the repository root. It derives the feature slug
from the current branch name automatically:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/archive-kb/scripts/archive-kb.sh"
```

To preview what would be archived without making changes:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/archive-kb/scripts/archive-kb.sh" --dry-run
```

To archive a specific slug (override branch detection):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/archive-kb/scripts/archive-kb.sh" my-feature-slug
```

## What It Archives

The script discovers artifacts matching the feature slug:

| Directory | Match Pattern | Type |
|-----------|--------------|------|
| `knowledge-base/project/brainstorms/` | Filename contains slug | File glob |
| `knowledge-base/project/plans/` | Filename contains slug | File glob |
| `knowledge-base/project/specs/feat-<slug>/` | Exact directory name | Directory match |

All `archive/` subdirectories are excluded from discovery.

## When to Use

- During the compound skill's archival step (Step E in compound-capture)
- After completing a feature when brainstorm/plan artifacts should be archived
- During the ship workflow to archive feature artifacts before merge

## Evidence route after the archive commit

Run this block only when the arm check in
[review-evidence-comment.md](../review/references/review-evidence-comment.md) printed `ARM_CHECK refused`
right after ship Phase 6.45's archive commit; do not run the archive script again for it. Use its own Bash call from
the checkout's cwd, with every `PR_NUMBER` token replaced. It never arms: the arm check still decides, because the
new comment only names a head and the next arm-check call re-reads everything from GitHub.

`L` is the first line of the latest `Review-Evidence:` comment, the same comment the arm check reads, and only
when its author is `OWNER` or `MEMBER`; otherwise `L` is empty and the block refuses (CTO R7: a newer comment from
any other author, such as a failing re-review, is never skipped in favour of an older passing one; #12721 is the arm
check's own author gap). The checker applies the arm check's `coverage=full` and `unresolved-P1-P2=0` conditions to
`L` itself (`reason=bad-evidence`) and reads the evidence head only from `L`, so a typed head cannot launder
unreviewed commits; it takes only a full 40-hex head (an evidence line with a short head refuses `bad-evidence`). The
posted line is rebuilt from those checked fields, never copied: `head=` is the full archive commit and
`carried-from=` the head `L` named. Before posting, the block re-reads `L` and refuses if the latest evidence line
changed meanwhile. It refuses when any commit follows the archive commit (`not-one-commit`), such as ship's
feature-tweet draft or a stale-reference repoint: run `soleur:review` then. Each outcome prints one `ARCHIVE_ROUTE`
line naming the next step: `posted` (re-run the arm check), `refused` with the checker's verdict (`reason=<token>`,
listed by `--help`) or `checker did not run` (run `soleur:review`), `refused: plugin root` (the root is unset,
relative, not a Soleur install, or inside this checkout, whose copy the commit under check could have changed: re-run
with `CLAUDE_PLUGIN_ROOT=<installed plugin root>` as a prefix in the same call, the root being a loaded soleur
skill's quoted "Base directory" cut at its last `/skills/`; else run `soleur:review`), `read-failed`
(re-run this block once, then `soleur:review`) or `post-failed` (re-run the arm check first: the comment may have
landed; if it refuses, re-run this block).

```bash
q='[.comments[]|select(.body|test("^\\s*review-evidence:";"i"))]|last|if . != null and (.authorAssociation=="OWNER" or .authorAssociation=="MEMBER") then .body|split("\n")[0] else "" end'
K="${CLAUDE_PLUGIN_ROOT}/skills/archive-kb/scripts/archive-commit-check.sh"
_top=$(git rev-parse --show-toplevel 2>/dev/null)
if ! [[ "${CLAUDE_PLUGIN_ROOT}" == /* && -r "${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json" && -f "$K" && ( -z "$_top" || "$(realpath "${CLAUDE_PLUGIN_ROOT}")/" != "$_top/"* ) ]]; then
  echo "ARCHIVE_ROUTE refused: plugin root unset, relative, not a Soleur install or inside this checkout ($K); re-run with CLAUDE_PLUGIN_ROOT=<installed plugin root> in the same call, or run soleur:review"
elif ! { L=$(gh pr view PR_NUMBER --json comments --jq "$q") && H=$(gh pr view PR_NUMBER --json headRefOid --jq .headRefOid); }; then
  echo "ARCHIVE_ROUTE read-failed: re-run this block once; if it fails again, run soleur:review"
else
  M=$(bash "$K" --evidence-line "$L" "$H" | tail -1)
  C=$(sed -n 's/^ARCHIVE_COMMIT_PURE=1 commit=\([0-9a-f]\{40\}\) .*/\1/p' <<<"$M")
  E=$(sed -n 's/^Review-Evidence: head=\([0-9a-f]\{40\}\)[; ].*/\1/p' <<<"$L")
  if [ -z "$C" ] || [ -z "$E" ]; then
    echo "ARCHIVE_ROUTE refused: ${M:-checker did not run}; run soleur:review"
  elif ! L2=$(gh pr view PR_NUMBER --json comments --jq "$q"); then
    echo "ARCHIVE_ROUTE read-failed: re-run this block once; if it fails again, run soleur:review"
  elif [ "$L2" != "$L" ]; then
    echo "ARCHIVE_ROUTE refused: the latest evidence comment changed during the check; run soleur:review"
  elif gh pr comment PR_NUMBER --body "Review-Evidence: head=$C; archive-commit route; coverage=full; unresolved-P1-P2=0; carried-from=$E
$M" >/dev/null; then
    echo "ARCHIVE_ROUTE posted head=$C: re-run the arm check"
  else
    echo "ARCHIVE_ROUTE post-failed: $M; re-run the arm check first, and if it refuses, re-run this block"
  fi
fi
```

## Notes

**No `secret-scan-allow-rename` label is required for archival.** The destinations here (`knowledge-base/project/{plans,specs}/archive/`) match the gitleaks path allowlist — but so do the sources, so the `git mv` creates no new unscanned surface. `rename-guard` exempts allowlist -> allowlist renames per rename pair; see [secret-scanning.md](../../../../knowledge-base/engineering/operations/secret-scanning.md).

- The script calls `git add` before `git mv` to handle untracked files
- A single timestamp is generated per invocation for consistency
- Exit code 0 for success (including "no artifacts found")
- Exit code 1 for errors (not in git repo, invalid arguments)
- Spec directories are moved as a whole via `git mv` on the directory
- [archive-commit-check.sh](./scripts/archive-commit-check.sh) `--evidence-line <line> <H>` prints `ARCHIVE_COMMIT_PURE=1` only when the one commit after the Review-Evidence head is a pure move made by this script (same modes, whole directories, content equal to the source or to this script's link rewrite, no moved path read by code or named by a symlink); the `## Evidence route after the archive commit` block above runs it.
