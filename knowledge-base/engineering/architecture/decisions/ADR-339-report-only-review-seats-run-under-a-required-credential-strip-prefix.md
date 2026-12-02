---
title: "ADR-339: Report-only review seats run under a required credential-strip prefix"
status: active
date: 2026-12-02
deciders: [CTO]
issue: 13331
refs: [13316, 13340, 7797]
---

# ADR-339: Report-only review seats run under a required credential-strip prefix

## Status

Active. Implemented by `plugins/soleur/hooks/review-seat-guard.sh` (PR closing `#13331`).

## Context

On 2026-12-02 a report-only review seat (`soleur:engineering:review:security-sentinel`, PR `#13316`'s
verification pass) ran `L=$(ls scripts/*trace*lint* scripts/lint-*trace* | head -1); bash "$L"`. `$L`
resolved to a lint baseline, a DATA file listing 18 script paths, and bash executed each one with no
arguments under the operator's live `gh` and `doppler` logins. Three of them ran a production write
when given no arguments. A second seat on PR `#13340` ran `git init`/`add`/`commit` in the live
worktree because a bare `cd "$SBX"` did not carry to its next call. Review seats inherit the
operator's whole environment, and "report-only" was a sentence in a prompt, not a mechanism.

The same PR closes the other half: the five no-argument write paths now refuse with exit 64 unless
given `--apply`.

## Decision

1. **Scope.** A plugin PreToolUse `^Bash$` hook decides only when the envelope's `agent_type` matches
   `^soleur:engineering:review:`. The key was measured on a real seat (CLI 2.1.334): a plugin agent
   arrives as `soleur:engineering:review:<name>`, the main session sends no `agent_type`. Everything
   else exits 0 with no output.
2. **A required prefix, not a rewrite.** Every seat Bash call must begin with:

   ```text
   unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT BASH_ENV ENV; export GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1;
   ```

   followed by a space, tab or newline. The deny reason quotes it, so a seat retries correctly. No
   `updatedInput`: PreToolUse hooks run in parallel on the original input, and a rewrite would
   compose unpredictably with `grep-rewrite.sh`.
3. **Deny-only.** Inside a seat the guard emits `deny` with a rule id, or nothing. Never `ask` or
   `defer`: a deferred call silently ends a subagent, while a deny returns its reason and the seat
   continues (measured in the same capture). Rules: `RS-PREFIX`, `RS-NET` (gh, doppler, curl, wget,
   nc, ssh, scp, sftp, terraform, tofu; remote git verbs), `RS-SHELL` (a command name or shell or
   interpreter operand from a variable, substitution or file read; unquoted globs; a shell on stdin,
   `-c`, login or a non-`.sh` operand; eval, sudo, su; xargs/find -exec running `{}` or a shell),
   `RS-REASSIGN` (changing a prefix variable), `RS-CD` (only cd), `RS-PARSE` (the lexer or jq/perl
   failed inside a seat).
4. **Hosted sessions** set `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` through `AGENT_ENV_OVERRIDES`: they
   carry no operator login to protect (the ADR-277 D8 precedent). Devin (`exec`, no `agent_type`) and
   OpenCode (no `agent_type` in the adapter envelope) record the guard as skip / absent-with-reason.
5. **Agent definitions** no longer tell seats to run `gh` or `doppler`; they read the PR body and
   query output from the brief and report "not provided" when absent.

## Consequences

- A seat that forgets the prefix loses one call to `RS-PREFIX` and recovers from the deny reason.
- Wrappers (timeout, env, rtk, xargs, …) are not parsed: every later word is judged as a command
  name. This over-denies (`timeout 10 grep gh f`), never under-denies. The list is a superset of
  `destructive-command-guard.sh`'s `decide_walk` arm, enforced by the suite.
- `RS-PARSE` inside a seat is a scoped exception to ADR-157 (an unreadable input asks), in the
  same shape as ADR-256: the seat is report-only, so a deny never blocks its own repair.

## Non-goals and residuals

The guard is a seatbelt against accidental credentialed or networked execution, not a sandbox
against an adversarial seat. Not closed, recorded here:

- `~/.netrc`: git over https reads it and no environment variable disables it short of moving
  `HOME` (present and empty on the operator host, 2026-12-02).
- Credential variables outside the unset list (none matched for GitHub or Doppler on the operator
  host, names-only listing 2026-12-02).
- Network through no named client: `npx`/`npm` package fetches, `node -e fetch(…)`, `python3 -c`.
- A command spelled to evade the lexer's model (the lexer models what bash executes; it is not a
  closed-world parser).

## Verification

`plugins/soleur/test/review-seat-guard-hook.test.sh`: 97 rows on the captured envelope including
the verbatim incident command, prefix runtime rows against real `gh`, `git` and `doppler`, and
mutants M0-M17, each proven to land and to turn a target row red.
