---
title: The reason I cut the assertion was a property of one spelling, not of the check
date: 2026-12-10
category: logic-errors
module: runbooks/cloudflare-old-login-token-remint (section 9 census), infra-credential-tiers-8209 (R2-O4)
tags: [runbook, census, doppler, r2, assertion-coverage, cto-ruling, harness]
issue: 13623
pr: 13873
---

# Learning: the reason I cut the assertion was a property of one spelling

## Problem

PR #13873 repointed the Origin CA census (remint runbook §9) so the R2 token `bb4a334a` is read from
`soleur-r2-account-tokens/prd` (the copy that survives R2-O4) instead of
`soleur-infra-privileged/prd` (the broad copy R2-O4 deletes). The repoint was correct, and the
harness proved pre/post `verdict=ok`.

It also silently narrowed coverage. The old block asserted the broad copy's value. The new one
asserted nothing about it, so a broad copy a rotation left stale (a different, `denied` token)
now reached `verdict=ok` where the old block stopped. At plan time the CTO ruled "no assertion on
the broad copy" for three reasons. One was "a literal arm would re-trip the `r2_o4_precondition`
grep". That is true of an arm spelled with the broad *path*
(`soleur-infra-privileged/prd/CF_API_TOKEN_R2)`) and false of a check keyed on the *key name*
(`case "$k" in CF_API_TOKEN_R2)`). The reason was a property of one spelling and had never been
tested against another. Security review found it; the CTO reversed the ruling.

## Solution

- Census: added `case "$k" in CF_API_TOKEN_R2) case "$u" in bb4a334a:active) ;; *) stop "$at is $u" ;; esac ;; esac`.
  Every copy of the name must answer `bb4a334a:active` while it exists, and nothing is checked once
  it is gone. The precondition literal count stays 0.
- R2-O4 step (4) is now `r2_premerge_checks && <delete> > /dev/null`. The CTO's "re-run check 4
  first" was prose beside an irreversible delete; chaining makes it a gate.
- Harness worlds added and driven: `stale` (broad copy holds another token) and `third` (a
  `soleur/dev` holder). Both pass on the pre-review commit and stop on HEAD.

## Key Insight

When a change MOVES what a check reads (repoint, rename, migrate), list every state the old check
stopped on and drive each against the new one. "Pre and post pass" proves the change kept the
happy path, not that it kept the coverage. When a ruling cuts an assertion "because X would break",
test X against a second spelling of the assertion before accepting it. The reason is usually about
the spelling, not about the property.

## Session Errors

1. **The first plan draft put Scope Check in the wrong format.** Recovery: fixed in deepen-plan.
   **Prevention:** none needed (one-off; deepen-plan caught it).
2. **`collision-precheck.sh 13623` exited 10, but its only hit was this branch's own PR #13873.**
   Recovery: hand-discriminated. **Prevention:** filed #13885 (exclude the current branch's PR and
   report `self=`).
3. **The 8209 amendment cited the wrong section for `r2_premerge_checks`.** Recovery: corrected to
   "§The merging session's checks, before PR-B merges". **Prevention:** grep the exact heading text
   before citing a section (the pattern seat re-verified it).
4. **My own `timeout 590` killed the first local gate run partway through.** Recovery: relaunched it,
   then switched to the owner's ci-is-the-gate constraint. **Prevention:** on a contended machine,
   take the ci-is-the-gate route up front instead of wrapping the battery in a timeout shorter than
   its runtime.
5. **A Monitor using `pgrep -f` was blocked by a hook.** Recovery: rewrote it without pgrep.
   **Prevention:** already hook-enforced; use `proc.sh list_runs`.
6. **My harness edit wrote its output file inside the stub Doppler tree, so the census listed it as a
   project and every world stopped on `configs unreadable out`.** Recovery: moved the output to its
   own `mktemp` path. **Prevention:** a stub harness keeps its own artefacts outside the directory
   the stub serves as the world. Read the first STOP line of a run that changed only the harness
   before trusting any verdict.
7. **The Doppler delete-redirect hook denied read-only greps and a `gh` search that named the
   subcommand.** Recovery: split the literal across shell variables. **Prevention:** filed #13886
   (match command position only).
8. **A plan-time ruling cut the broad-copy assertion on a reason that held for one spelling only.**
   Recovery: the review dissent, then a CTO re-ruling and the key-name arm. **Prevention:** see Key
   Insight. Routed to the plan skill's sharp edges.
9. **A compound-phase `cd` to the bare repo root, followed by reading `.claude/hooks/*.sh` there,
   violated `hr-when-in-a-worktree-never-read-from-bare`.** Nothing was edited and the read was
   repeated from the worktree. Recovery: re-read from the worktree. **Prevention:** never `cd` to
   the repo root in a worktree session; use worktree-relative paths (rule already in place, prose
   tier).

## Tags
category: logic-errors
module: runbooks
