# Issue-filing checklist (`gh issue create`)

One checklist for every skill that files an issue (review, work, ship). Each line below is a refusal the filing
gate has given at least once; running them in order makes a filing one pre-check plus one call instead of up to
four attempts.

1. **Write the body with the Write tool, under the worktree**, for example
   `<worktree>/.soleur/runs/<run>/issue-body.md`. Not the session scratchpad (the hook may be unable to read it),
   and never with a heredoc in the same Bash call as the filing (the file does not exist yet when the gate reads it).
2. **Pass a literal absolute `--body-file` path**: no `$VAR`, no `~`, no relative path. The gate reads the file
   before the shell expands anything, so a path it cannot expand is refused as unreadable.
3. **Run `gh issue create` as its OWN Bash call, with no other command in front of it.** The gate credits each
   filing only with flags on its own argv, as a shell lexer reads it (ADR-256): a flag on another command in the
   call is not that filing's exit, and an unparseable call is refused or asked about (#7941/PR #8070).
4. **Pass `--milestone` by title** (for example `--milestone "Post-MVP / Later"`; see
   `knowledge-base/product/roadmap.md` for feature issues).
5. **Choose exactly one filing exit up front:**
   - `--label meta/machinery`: a finding about Soleur's own verification machinery (a guard, gate, ledger or probe).
   - Two body lines: `User-Impact: <...>` naming something a user receives with a taxonomy word (a route, page,
     component, CLI command, email or document) from `.claude/hooks/lib/user-surface-taxonomy.txt`, as a WHOLE
     singular word ("routes" or "documents" fails the word boundary, #11715), and `Fix-Size: <N> lines / <M> files` in bare measured integers
     (`Fix-Size: 40 lines / 3 files`, never `~40` or `a few`). A size inside the inline threshold (at most 100
     lines and 4 files, ADR-131) is refused: fix it inline in the PR instead.
   - A whole-line `Mandated-By: <rule-id>` in the body (an `hr-` or `wg-` id), on its own line, when a rule
     mandates the filing or the blocker is authority rather than size.
6. **In the soleur repo, run the dry-run once before the real call:** pass the same arguments, without the leading
   `gh`, to [filing-dry-run.sh](../../../../../.claude/hooks/lib/filing-dry-run.sh):
   `bash <repo-root>/.claude/hooks/lib/filing-dry-run.sh issue create --title "…" --body-file <abs path> --milestone "…" …`.
   It runs the real filing hooks on a synthesized envelope, never calls `gh`, and prints one
   `FILING_DRYRUN verdict=` line (exit 0 allow, 1 deny, 3 ask or defer, 2 its own error). Fix what a non-allow line
   names, then make the real call. A `$VAR` in `--body-file` is not caught there (the shell expands it before the
   script runs), so line 2 stays a checklist line.

Learnings behind these lines:

- `knowledge-base/project/learnings/workflow-patterns/2026-09-25-issue-filing-gate-body-file-needs-absolute-path-in-worktree.md`
- `knowledge-base/project/learnings/2026-10-24-issue-filing-gate-fix-size-wants-bare-measured-numbers.md`
- `knowledge-base/project/learnings/workflow-patterns/2026-11-19-filing-gate-body-file-abs-path-and-taxonomy-word.md`
