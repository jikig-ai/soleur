---
title: "Reverting every fixed site at once proves only one of them"
date: 2026-12-18
category: test-failures
module: apps/web-platform/infra/scripts (operator-bootstrap generated scripts)
tags: [mutation-testing, red-green, bash, BASH_SOURCE, operator-script, plan-probe]
issues: ["#14383", "#14396", "#14402", "#12158"]
---

# Learning: reverting every fixed site at once proves only one of them

## Problem

`relay-inngest-flip-read-token.sh` failed with `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE` for every stage when
run by a relative path. `main()` does `cd "$INFRA_DIR"` before `dispatch_stage()`, and
`dispatch_stage()` read its stage table from `"${BASH_SOURCE[0]}"`, which is relative to the old
cwd. There were four such reads: the class lookup, the unknown-stage `soleur_op_list`, and the
impact and rollback reads.

The plan's RED step put the unfixed script against the new row w.19, with all four reads reverted at
once. It measured 104/1 and treated that as proof of the row. Review (test-design-reviewer TD-1)
then reverted each site alone. Three of them red w.19. The fourth, the unknown-stage list read,
left the suite at 105/0: no row ran an undeclared stage by a relative path.

## Solution

- All four reads now use `"$SCRIPT_REAL"`. This is the `readlink -f` path that the plan digest
  already hashes. The brief prescribed `$SCRIPT_PATH`, but that variable resolves its directory by
  text. With `<symlinked-dir>/../<script>`, it names a different file from the one that runs, so the
  stage table and the digest would come from two files (A1/SP-1). It fails closed, but with two
  sources of truth.
- Row st.5r runs `--stage all` by the relative path. It asserts exit 64 and the exact ordered list
  of the three stages, which kills both the revert mutant and a delete-the-call mutant.
  `MIN_CASES` went from 104 to 106.
- Measured: each of the four sites, reverted alone, reds exactly one row (w.19 for three, st.5r for
  one). The unmutated suite passes 106/0.

## Key Insight

A RED run that reverts N fixed sites together is one mutant, and it pins only the site that fails
first. Write the RED step per site: revert each one alone, and name the row that reds for it. A site
that no row reds is an untested part of the fix, however green the all-sites RED looked.

A fix that renames a token also invalidates every machine-run probe that greps for the old token.
Here that was the plan's Observability `discoverability_test`, which printed 0 after the review
switched variables (AS-F1, P2). The same applies to count-based ACs: a code comment containing the
literal `BASH_SOURCE` would have moved AC2 from 6 to 7.

## Session Errors

1. **The commit was blocked by the operator-apply hook.** The heredoc commit message quoted `--stage`
   and apply text. — Recovery: `git commit -F <file>`. — **Prevention:** write commit messages that
   name operator commands to a file from the start.
2. **`pgrep -f` was blocked.** — Recovery: `plugins/soleur/scripts/lib/proc.sh list_runs`.
   — **Prevention:** already hook-enforced. The deny names the replacement.
3. **Monitor was blocked while commits were unpushed.** — Recovery: secret scan, push, re-arm.
   — **Prevention:** push before arming a Monitor (hook-enforced).
4. **The `gh` API rate limit (HTTP 403) hid main's CI state.** — Recovery: none needed. CI on the PR
   is the merge gate. — **Prevention:** one-off. Do not poll `gh run list` in a loop.
5. **The technical-ruling gate rejected the shape of rows 9–11.** — Recovery: reformatted them
   as `Ruled by CTO agent, <date>: <decision> - <rationale>`. — **Prevention:** gate-enforced.
6. **The affected gate expired its budget under sibling contention.** Its real failures were
   environmental vitest ones only (git-auth host git, decide-boundary timeout). — Recovery: re-ran
   the failing files in isolation. — **Prevention:** one-off. CI's required check is authoritative.
7. **A comment carried the literal `BASH_SOURCE`, which would have broken AC2's count of 6.**
   — Recovery: reworded before commit. — **Prevention:** after editing a file that a count-based
   AC greps, re-run that AC before committing.
8. **`gh issue create` was refused four times.** The causes were a heredoc and `gh` in one command (so
   the body file was never written), a missing milestone and filing exit, a body file outside
   `.soleur/runs/`, and a `User-Impact:` line that named no user surface. — Recovery: wrote the body
   with the Write tool under the run dir and used `Mandated-By: wg-when-an-audit-identifies-pre-existing`.
   — **Prevention:** for a tooling-only residual, write the body with the Write tool under
   `.soleur/runs/<run>/` and use a `Mandated-By:` line. Add `--milestone` every time.
9. **A combined push and fix-round setup command was blocked wholesale by the unpushed-commits
   hook.** — Recovery: ran the scan, the push and the rest as separate calls. — **Prevention:**
   make the push its own Bash call.
10. **A review fix renamed the token that the plan's `discoverability_test` greps.** —
    Recovery: rewrote the probe in fix round 2. — **Prevention:** an addition to the
    run-every-prescribed-command bullet in `plan-sharp-edges.md`: the plan prescribes a task to
    re-run every plan probe and AC that greps the old token after a review amendment renames or
    replaces the mechanism.
11. **The RED step reverted all four sites at once.** — Recovery: review TD-1 added st.5r, and each
    site was then measured alone. — **Prevention:** a routed bullet in `plan-sharp-edges.md`. For a
    fix that changes N independently reachable sites the plan prescribes per-site RED; sites that
    all feed one OR'd check are stripped together instead (the negative-control bullet).
12. **The brief's `$SCRIPT_PATH` was taken without checking it against the file the digest
    hashes.** — Recovery: switched to `$SCRIPT_REAL` in review. — **Prevention:** when a fix names a
    "self path" variable, check that it is the same resolved path the integrity check hashes.

## Tags

category: test-failures
module: operator-bootstrap generated scripts
