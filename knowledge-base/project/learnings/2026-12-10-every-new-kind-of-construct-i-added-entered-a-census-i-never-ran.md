---
title: Every new kind of construct I added entered a census I never ran
date: 2026-12-10
category: workflow-issues
module: infra/ci
tags: [repo-global-ratchet, census, file-selected-suites, terraform, sentry, byte-budget, bastion]
issue: 12867
pr: 13894
---

# Learning: every new kind of construct I added entered a census I never ran

## Problem

On #13894, the review fix round (R6–R10) was verified locally with the suites that reference the
changed files. Every one of those suites was green. CI then failed 11 jobs on `994e0eba41`, and none
of the failures was a defect in the feature. Each was a repo-global census that counts a KIND of
construct, with no reference to any file the diff touched:

| Construct this PR added | Census that counted it |
|---|---|
| `sentry_project`, `sentry_key` (first of their types) | `encryption-posture-ledger.json`; `test-destroy-guard-sentry-scope-guard.sh` `COVERED_TYPES` |
| A file named `bastion-*.tf` under `infra/sentry/` | `bastion-lint.py`'s rule that no push workflow wakes on a bastion file |
| A `terraform_remote_state` in the main root | `git-data-root-key.test.sh` `PARENT.no-remote-state`; `r2-legacy-endpoint-shrink.test.ts` |
| A sourced library that calls `mktemp` | `lint-trap-tempfile-ownership.highwater` |
| A new sandboxed systemd unit | `credential-persist-home-guard.test.sh`'s association map |
| Test fixtures holding `10.0.1.10` and `"web-1"` | `web-hosts-generic.test.sh`'s web-1 ratchet |
| `deploy.` re-pointed through a local | `cutover-inngest-workflow.test.sh` D5 |
| 16 copies of a 170-byte comment | `workflow-file-size.test.ts` (488,000-byte ceiling) |
| A rationale heading without the canonical pointer | `workflow-file-size.test.ts` pointer/heading bijection |

## Root cause

A file-based suite selection answers "which tests read the files I changed?". A census answers "how many
X exist in the tree?". The second question has no file in it, so no selection by changed path can
return it. That is already recorded as a rule in `work/SKILL.md` ("a file-selected suite set cannot see
a repo-global ratchet"). This session measured its cost a fourth time: one CI cycle and ~11 fixes, each
one cheap and each one invisible until CI ran.

## Solution

Each census was satisfied by changing the code to fit what the census protects, not by moving a baseline
to fit the code:

- **New types:** the destroy filter's coverage note records why the two Sentry types need no nested
  clause (`block_types: []` at provider 0.15.7). Rows T24–T25 prove a delete of either trips the gate.
- **Over-broad predicate:** `PARENT.no-remote-state` was narrowed to its real property: no reader of the
  root-key state, and no reader without a literal key. Its M9 mutant still reds.
- **Ratchets:** fixtures moved to web-3 (`10.0.1.12`), and the test now reads web-1's IP from
  `variables.tf`. The ceiling was raised only for real-tree mutation texts, with the reason recorded.
- **Byte budget:** the repeated comment moved to the rationale runbook behind one canonical
  `# Rationale: … §F8 connector guards` pointer.
- **Shrink list:** the remote-state reader moved into `main.tf`, which is already listed, so it moves
  with its root at #13199 P4. It is not a new root.

## Prevention

Before the first push of a diff that adds a construct of a KIND the repo has not seen in that place,
grep the censuses for the kind's token, not for the file:

```bash
git grep -lE '<type-or-token>' -- 'scripts/*' 'tests/*' 'plugins/soleur/test/*' 'apps/**/*.test.sh' '*.highwater' '*ledger*.json'
```

Use the resource type, `terraform_remote_state`, `mktemp`, the unit's `ExecStart` binary, the literal
IP, or the workflow name. A diff that adds a resource type, a data source, a systemd unit, a workflow
comment block or a host literal owes this grep. The full CI battery is the other route; when it is
reaped locally (#13874), CI is the battery.

## Session Errors

1. **The `pg_rc` fixture counter was incremented inside `$( )`, so every plan fixture wrote `plan1.json`.**
   **Prevention:** never mutate a counter in a command substitution: it runs in a subshell. Name
   fixture files explicitly, as the fix did.
2. **A `bash <lib> connector-guard-plan` line in `bastion-host-replace.yml` reddened the S8/S9 closed
   sets.** The workflow suite forbids a `bash` indirection in a step. **Prevention:** before adding a
   line to a workflow guarded by a closed-set suite, read that suite's S8/S9 lists and use the sourced
   function form.
3. **The apply steps lacked `SENTRY_ACTIONS_RO_TOKEN`, so the new guard would refuse every bastion
   replace.** **Prevention:** when a guard gains a read, grep every step that runs it and add the
   secret in the same edit. The workflow suite's STEP_ENV row now pins it.
4. **`gh issue create` was refused until it carried `--milestone`, a filing exit and a body file
   written by Write.** **Prevention:** follow the filing recipe from the first call: Write the body,
   then `--milestone` and `--label meta/machinery`.
5. **A reshaped census floor read `$1` and bound `MIN_CASES` outside the cut window, so
   `guard-vacuity-floor` could not construct its mutant (17 to 18 failures).** **Prevention:** keep a
   floor's threshold directly above its `if`, and never reference positional arguments in a floor.
6. **`context-reviewed-gate` denied the `origin/main` merge commit for main's own glossary
   `last_reviewed` bump.** **Prevention:** filed #13927 (a merge exemption against both parents). Until
   then, scope the trailer to the exact file and say in the commit that the bump came from main.
7. **A stray `git stash list` inside a compound command was blocked.** **Prevention:** inspect history
   with `git log` or `git show`. Never type `stash` in a worktree command, even read-only.
8. **A battery script written by a heredoc that also ran `rm -rf $L` was blocked by the protected-path
   hook,** which resolved `$L` as unset. The background run then exited 127 on the missing script.
   **Prevention:** write scripts with the Write tool into the scratchpad, and never pair `rm -rf` with a
   variable defined in the same command.
9. **Eleven CI jobs failed on repo-global censuses no file-selected suite could see** (the table above).
   **Prevention:** the census grep in §Prevention, before the first push.
10. **I repeated a 170-byte comment 16 times in a workflow whose header says prose belongs in the
    rationale runbook.** **Prevention:** read a byte-budgeted file's header before adding to it, and put
    one pointer in the file.
11. **I wrote a non-canonical pointer line, so the pointer/heading bijection test failed.**
    **Prevention:** copy an existing `# Rationale: <runbook> §<id>` line's exact shape.
12. **New fixtures used prod web-1's `10.0.1.10`, against #12910's web-3 guidance.** **Prevention:**
    synthetic fixtures use web-3 / `10.0.1.12`. A test that must name the real tree reads the value
    from `variables.tf`.
13. **I misread `--census` output (a bare count) as per-file rows, and diffed against a `git archive`
    tree with no git metadata, which censused nothing.** **Prevention:** run a lint's `--help` first,
    and census `main` with `git grep <rev>` rather than from an extracted tree.
14. **The PR body said a merge fires four workflows after the Sentry file made it five.** Inherited
    framing, caught before ship. **Prevention:** re-derive "what a merge fires" from each workflow's
    push filter against `git diff --name-only origin/main...HEAD` whenever the diff gains a file
    under a new root.
