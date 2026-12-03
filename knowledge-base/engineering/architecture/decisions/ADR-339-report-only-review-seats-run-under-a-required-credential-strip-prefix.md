---
title: "ADR-339: Report-only review seats run under a required credential-strip prefix"
status: active
date: 2026-12-02
deciders: [CTO]
issue: 13331
refs: [13316, 13340, 9449, 7797]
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
worktree because a bare `cd "$SBX"` did not carry to its next call (`#9449` was the same class:
`git checkout --detach` in the live tree). Review seats inherit the operator's whole environment, and
"report-only" was a sentence in a prompt, not a mechanism.

The same PR closes the other half for the five scripts the incident census found: they now refuse
with exit 64 unless given `--apply`. More scripts write production on no arguments; they are a
follow-up (Residuals).

## Decision

1. **Scope.** A plugin PreToolUse `^Bash$` hook decides only when the envelope's `agent_type` matches
   `^soleur:engineering:review:` or is exactly `soleur:engineering:research:git-history-analyzer`
   (every review panel spawns it). The key was measured on a real seat (CLI 2.1.334): a plugin agent
   arrives as `soleur:engineering:<group>:<name>`, the main session sends no `agent_type`. Everything
   else exits 0 with no output. The match is by name: a customer's own agent under that namespace is
   confined too, and a renamed copy of a review agent is not.
2. **A required prefix that makes credentials unreachable, not a rewrite.** Every seat Bash call must
   begin with:

   ```text
   unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS BASH_ENV ENV; export HOME=/dev/null/soleur-seat XDG_CONFIG_HOME=/dev/null/soleur-seat XDG_CACHE_HOME=/dev/null/soleur-seat XDG_RUNTIME_DIR=/dev/null/soleur-seat DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null/soleur-seat GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=;
   ```

   followed by a space, tab or newline. The hook source is the canonical copy; the suite holds an
   independent one. The deny reason quotes it, so a seat retries correctly. No `updatedInput`:
   PreToolUse hooks run in parallel on the original input, and a rewrite would compose unpredictably
   with `grep-rewrite.sh`.

   Measured on the operator host (2026-12-02, outputs discarded, no network):
   - `gh` keeps its token in the system keyring and reaches it over D-Bus. With a fresh `HOME`, a dead
     `XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS` unset, `gh auth token` still returned the token:
     gh falls back to `/run/user/<uid>/bus`. Only a dead bus address (`unix:path=/dev/null/…`) closed it.
   - Moving `HOME` makes the plain-text stores unreachable: `~/.doppler` (a plain-text token),
     `~/.config/gh`, `~/.git-credentials`, `~/.netrc`, `~/.docker/config.json`, `~/.npmrc`.
   - The repo's own `.git/config` sets credential helpers that call `gh auth token`; they survive
     `GIT_CONFIG_GLOBAL=/dev/null`. `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper
     GIT_CONFIG_VALUE_0=` resets the helper list, and `git credential fill` then runs no helper.
   - Seats still work: `git diff`, `git log`, node, bun, `npx --no-install vitest`, `bun test`, bash
     suites and the sandbox allocator ran under the prefix.
3. **Deny-only.** Inside a seat the guard emits `deny` with a rule id, or nothing. Never `ask` or
   `defer`: a deferred call silently ends a subagent, while a deny returns its reason and the seat
   continues (both measured in the same capture; an `ask` in a headless seat was not measured). The
   rule ids and their exact spellings are in the hook header; in summary: `RS-PREFIX`; `RS-NET` (named
   network or credential clients, remote git verbs); `RS-SHELL` (a command or shell/interpreter operand
   from a variable, substitution or file read, except a literal `${CLAUDE_PLUGIN_ROOT}/<path>.sh`; globs;
   a shell on stdin or `-s`, `-c`, login or a non-`.sh` operand; eval, sudo; xargs/find running a `{}`
   placeholder, a shell, or a wrapper with no command; `env -S`); `RS-REASSIGN` (changing a prefix
   variable, `env -i`/`env -`); `RS-WRITE` (a git verb that writes the repository or working tree,
   unless the same call targets `"${SBX:?}"`); `RS-CD` (only cd); `RS-PARSE` (the lexer, jq or perl
   failed, or the command is over 64 KB, 2,000 commands, 20,000 words or a 6-second budget).
4. **Hosted sessions** set `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` through `AGENT_ENV_OVERRIDES`. The
   reason is not that they hold no login: a hosted session holds a write-capable GitHub App
   installation token for the founder's repo (`GH_TOKEN`). The guard is off there because its prefix
   would overwrite the hosted git hardening carried in `GIT_CONFIG_COUNT` (`safe.bareRepository`), and
   the hosted ask path is unmeasured (the ADR-277 D8 precedent). The hosted exposure is a residual with
   its own follow-up. Devin (`exec`, no `agent_type`) records the guard as skip; OpenCode (no
   `agent_type` in the adapter envelope) as absent-with-reason; Antigravity registers it on
   `^(run_command|Bash)$`, but the guard decides only `Bash`, so a `run_command` call is not decided.
5. **Agent definitions and the review workflow** no longer tell seats to run `gh` or `doppler`. The
   lead passes the PR body, draft state and query output in the brief; in `review.workflow.js` the
   classify step (not a seat) fetches the PR into local refs and writes the metadata to a file.
6. **`--apply` here is a bare opt-in flag**, not ADR-264's approved-write token (a digest plus a
   receipt). It stops an accidental no-argument run; it does not prove a person approved the write.

## Consequences

- A seat that forgets the prefix loses one call to `RS-PREFIX` and recovers from the deny reason.
- Wrappers (timeout, env, rtk, xargs, busybox, …) are not parsed: every later word is judged as a
  command name, which over-denies (`timeout 10 grep gh f`). `.` and `source` are judged only in
  command position. The wrapper list is a superset of `destructive-command-guard.sh`'s `decide_walk`
  arm, enforced by the suite.
- A seat that mutates code works in an allocated sandbox and writes git there only behind
  `"${SBX:?}"`, which fails closed when `$SBX` did not carry to the call (`git -C ""` runs at the live
  root).
- `RS-PARSE` inside a seat is a scoped exception to ADR-157 (an unreadable input asks), in the
  same shape as ADR-256: the seat is report-only, so a deny never blocks its own repair.
- On a host where git trusts the checkout only through a global `safe.directory` (devcontainers,
  Codespaces, WSL `/mnt` checkouts), `GIT_CONFIG_GLOBAL=/dev/null` makes git refuse the repository
  ("dubious ownership"); the seat retries with `git -c safe.directory="$PWD" …`, which the guard allows.

## Non-goals and residuals

The guard is a seatbelt against the incident shapes, not a sandbox: a list of names cannot cover
every client or launcher, and it does not claim to. Not closed, recorded here:

- **Scope by name.** Report-only agents outside the scope: `legal-compliance-auditor` (added to some
  panels by hand), the plan-review domain leaders, the general-purpose structural-enumeration seat,
  any subagent a seat spawns, and the Monitor tool. Follow-up: decide scope by a marker set where the
  seat is spawned.
- **Hosted sessions.** The guard is off and seats hold the founder's installation token. Follow-up:
  give hosted report-only seats no write-capable token, then enable the guard with a prefix that keeps
  the hosted git hardening.
- **Customer credentials the prefix does not name.** A self-hosted customer's cloud, payment and
  database CLIs (`aws`, `kubectl`, `stripe`, `psql "$DATABASE_URL"`, `vercel`, `flyctl`,
  `wrangler`) read credentials from environment variables or files outside `HOME`'s known stores; the
  prefix moves `HOME` but does not unset arbitrary variables.
- **Unlisted launchers and clients:** `watch`, `script -c`, `parallel`, `tmux`, `systemd-run`,
  `strace`; `rsync`, `socat`, `openssl s_client`, `/dev/tcp`; `docker push`; package managers and
  inline interpreter code (`npx`, `npm`, `node -e fetch(…)`, `python3 -c`); `awk`/`perl` `system()`.
  With the prefix most of these reach the network without a host login.
- **git spellings:** `git -c alias.x='!…'`, `-c include.path=…`, `--config-env`, `remote add -f`,
  `archive --remote`, `send-pack`.
- **Reassignment forms the guard does not parse:** `printf -v`, `read`, `mapfile`, `declare -n`,
  `unset $(…)`.
- **Lexer gaps** shared with the destructive-command guard: a command hidden in a function body or a
  `coproc` (`function f { gh …; }; f`), brace expansion as the command name.
- **A script that resets its own environment** (`env -i HOME=…` inside a repo script) runs its
  children with whatever `HOME` it names; under the prefix that is the dead path unless the script
  hard-codes another.
- **Scripts that write production on no arguments** beyond the five gated here (at least eight
  ungated, about fourteen that depend on repo state). Follow-up: `--apply` on each plus a lint that
  fails CI on a new ungated writer (AP-025).

## Verification

`plugins/soleur/test/review-seat-guard-hook.test.sh`: the captured envelope with the verbatim
incident command; must-pass rows for everyday seat syntax (`[`, `find .`, the sandbox allocator,
`${CLAUDE_PLUGIN_ROOT}` scripts); one deny row per member of every name list; mutants M0-M30, each
proven to land and to turn a target row red with a decision; and runtime rows for the prefix, each
paired with a positive control that differs only in the mechanism (the keyring token, credential
files under `HOME`, a repo-local credential helper, git over ssh).

The operator can turn the guard off with `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` (exactly `1`; a
session restart is needed, because the hook reads the CLI process environment, not the seat's).
