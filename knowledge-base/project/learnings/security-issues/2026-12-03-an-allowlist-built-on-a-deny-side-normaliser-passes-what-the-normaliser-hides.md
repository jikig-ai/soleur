---
title: An allowlist built on a deny-side normaliser passes what the normaliser hides
date: 2026-12-03
category: security-issues
module: .claude/hooks (pre-merge-rebase.sh, ship-unpushed-commits-gate.sh, lib/incidents.sh)
tags: [hooks, fail-open, allowlist, normalisation, gh-pr-merge, review]
pr: 13484
related: [13441, 13490, 13491, 10315, 13456, 9454, 5192]
---

# Learning: an allowlist built on a deny-side normaliser passes what the normaliser hides

## Problem

PR #13484 lets `gh pr merge <N> --disable-auto` pass two merge gates. A disarm un-arms auto-merge, merges nothing, and is required before a CI-fix push. The pass-through helper `merge_disarm_only` failed open three times, and each fix exposed the next layer:

1. **e025fca189.** The helper judged each `gh pr merge` the hooks' detector had found. The detector only anchors at `^`, `;`, `&&` and `||`, so a real merge after `&`, `|`, `( )`, `if`, `xargs`, `eval`, `bash -c` or `gh api …/merge` was invisible to it. One visible disarm therefore passed the whole command (13 shapes).
2. **06ca3183cd.** The helper judged the WHOLE command, but over the `strip_command_bodies` output. That helper was built for deny-direction phrase detection (#5192): it blanks quoted spans and heredoc bodies so that a commit message *mentioning* `gh pr merge` is not mistaken for one. Fed into an allow decision, the same blanking hides what bash still runs. Four bypass classes, each reproduced end to end by the review panel:
   - `'--squash' '--subject' --disable-auto`: a squash merge with subject "--disable-auto".
   - `--disable-auto "$(gh pr merge 6 --squash)"`: bash runs `$(…)` inside double quotes.
   - `-R a&…`, `-R $(…)` and `--repo x|bash`: the value after `-R` was skipped without any charset check.
   - `--disable-auto\f# ; gh pr merge 5 --squash`: awk's `[[:space:]]` includes `\f\r\v`, but bash's blanks do not. The same mismatch appears in the `\`+newline join, which ran before the comment cut.
3. **531bf84bbd.** The helper now judged the raw command. But its first check, `[[ -n "${raw//[[:space:]]/}" ]]`, is quadratic in bash: 10 s on 80 KB. A hook that runs past its timeout does not block the tool, which is a third fail-open route.

The sibling `--help` pass-through (#9454, pre-existing) had the flag-value form of the same bug. `--squash --subject --help` merges with subject "--help", and so do `-st --help` (a pflag bundle) and `--squash > --help` (a redirect operand).

## Solution

`merge_disarm_only "$CMD"` now judges the raw command, in this order:

1. **One linear `tr` pass.** It deletes every allowed byte: tab, newline, and printable ASCII minus `" $ ' \ ` and the backtick. Anything left over means refuse. A real disarm never needs a quote, a substitution, an escape or a control byte.
2. **A non-blank check**, using `=~ [^[:space:]]`, which is linear.
3. **An awk pass under `LC_ALL=C`.** It splits segments on newline, `;`, `&&` and `||`, and splits words on `[ \t]` only. Every segment must be:
   - an optional prefix: `GH_REPO`, `GH_HOST`, `GH_PROMPT_DISABLED` or `NO_COLOR` set to a value, or `command`, `env`, `nice`, `sudo` or `rtk`;
   - then `gh pr merge`;
   - then `--disable-auto` as the only flag. `-R`/`--repo` is also allowed, with its value charset-checked. The remaining words are PR targets, `>/dev/null` or `2>&1`.

The help pass now skips the operand of any value-taking flag, of a short-flag bundle ending in `t`, `b`, `F`, `A` or `R`, and of a bare redirection operator.

`strip_command_bodies` now carries a **DENY-DIRECTION ONLY** warning in its header.

Tests:
- Every bypass above has a row, and each was RED against the commit before its fix.
- Single-guard rows make each guard the only reason for its refusal.
- A 1 MB input must be judged inside `timeout 10`.
- Both suites now have self-tests proving their assertion helpers can fail. `ship-unpushed-commits-gate.test.sh` gained a case floor (CASES=18).

## Key Insight

**A normaliser is safe only in the direction it was built for.** Blanking quoted text is fail-toward-firing for a deny gate: what it hides can only make the gate fire less on prose. Used for an allow decision, the same blanking is fail-open: what it hides is exactly what passes. Before building an allow decision on shared preprocessing, ask what that preprocessing deletes, and whether bash still executes it. Then judge the raw input with a charset that excludes everything the preprocessing would have hidden.

Two corollaries:
- **A whole-command allowlist is only as strong as its tokeniser's agreement with the shell.** Every place awk and bash disagree (whitespace class, comment versus continuation, quoting, a flag's value slot) is a separate bypass. Refusing the syntax outright (quotes, `$`, backslash, control bytes) costs a real disarm nothing and removes the disagreements instead of modelling them.
- **In a hook, runtime is a security property.** A timed-out PreToolUse hook does not block the tool, so a quadratic `${x//…}` or `*…*` glob over model-supplied input is a fail-open path. Use `tr` or `=~`.

## Session Errors

1. **The per-invocation pass-through (e025fca189) let piggybacked merges through.** Recovery: whole-command allowlist (06ca3183cd). **Prevention:** an allow decision must cover every byte bash will execute, not just the invocations a detector anchors. The review skill's "grade a fix commit as its own change" applies here.
2. **The whole-command allowlist judged the quote-blanked text (06ca3183cd), giving 4 bypass classes.** Recovery: judge the raw `$CMD` and refuse quotes, `$`, backtick, backslash and control bytes (531bf84bbd). **Prevention:** the DENY-DIRECTION ONLY warning in the `strip_command_bodies` header, at the point of reuse. The review skill's "ask what a gate normalises away" covers the reviewer side.
3. **A quadratic precheck in a hook.** Recovery: `tr` plus `=~`, with a 1 MB timing row (a6c146becf). **Prevention:** no `${x//…}` or `*…*` glob over hook input; this learning and the comment at the call site.
4. **A commit message overclaimed a closed class.** 531bf84bbd said it "closes the help pass's flag-value gap" while bundled flags still passed. Recovery: a6c146becf. **Prevention:** run the verification seat on every fix commit before claiming the class is closed, which this PR did.
5. **A dead census exception survived the awk rewrite.** Recovery: reverted to main's `boundary-prefix.test.sh`. **Prevention:** after a rewrite drops a dependency, grep for every exception that was written for that dependency.
6. **T-D1's "dirty tree" used an untracked file**, which `git diff HEAD` ignores, so half of that test checked nothing. Recovery: a tracked, modified file plus a reviewed-branch row. **Prevention:** a fixture meant to reach a deny must be paired with a row where that deny is the only thing that could fire.
7. **Hook refusals in the sandbox:**
   - a `git commit` inside a heredoc tripped the commit-on-main guard;
   - `rm -rf` and `git commit` on variable or not-yet-created paths were refused;
   - `pgrep -f` was refused.

   Recovery: put edit scripts in files, use literal paths, and run the create step as its own call. **Prevention:** none needed; the hooks worked as designed.
8. **One Bash call ran `gh issue create … | tail -1` and then `gh issue comment …`.** Only the comment's URL survived, the create had silently failed, and #13491 needed a retry. **Prevention:** one filing per Bash call, and confirm each issue number before citing it.
9. **Pre-compaction:** the scratchpad dir was missing (fixed with `mkdir -p`); the boundary-prefix census flagged `incidents.sh`; a stray `git stash list` was blocked. **Prevention:** one-off.

## Tags
category: security-issues
module: .claude/hooks
