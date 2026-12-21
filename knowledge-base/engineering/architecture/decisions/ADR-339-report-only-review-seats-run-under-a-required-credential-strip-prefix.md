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
   - Moving `HOME` makes the plain-text stores unreachable: the Doppler CLI directory (a plain-text
     token), gh's config directory, the git credential store, the netrc file, the Docker config and
     the npm config.
   - The repo's own `.git/config` sets credential helpers that call `gh auth token`; they survive
     `GIT_CONFIG_GLOBAL=/dev/null`. `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper
     GIT_CONFIG_VALUE_0=` resets the helper list, and `git credential fill` then runs no helper.
   - Seats still work on that host: `git diff`, `git log`, node, bun, `npx --no-install vitest`,
     `bun test`, bash suites and the sandbox allocator ran under the prefix. That host sets an absolute
     `XDG_DATA_HOME` and puts its toolchain directories on `PATH`; see Consequences for hosts that do not.
   - Not measured: macOS Keychain and Windows Credential Manager (gh reaches neither over D-Bus).
3. **Deny-only.** Inside a seat the guard emits `deny` with a rule id, or nothing. Never `ask` or
   `defer`: a deferred call silently ends a subagent, while a deny returns its reason and the seat
   continues (both measured in the same capture; an `ask` in a headless seat was not measured). The
   rule ids and their exact spellings are in the hook header; in summary: `RS-PREFIX`; `RS-NET` (named
   network or credential clients, remote git verbs); `RS-SHELL` (a command or shell/interpreter operand
   from a variable, substitution or file read, except a double-quoted literal
   `"${CLAUDE_PLUGIN_ROOT}/<path>.sh"`; globs; a shell on stdin or `-s`, `-c`, login or a non-`.sh`
   operand; eval, sudo; xargs or find `-exec` running a `{}` placeholder, a shell, or a wrapper with no
   command, with the command they run judged like any other; `env -S`); `RS-REASSIGN` (changing a
   prefix variable or `CLAUDE_PLUGIN_ROOT`, `env -i`/`env -`/`exec -c`, GNU's abbreviated long options
   included); `RS-WRITE` (a git verb that writes the repository, its configuration or the working
   tree; there is no exemption by spelling); `RS-CD` (only cd); `RS-PARSE` (the lexer, jq or perl
   failed, or the input is over 256 KB of envelope, 64 KB of command, 2,000 commands, 20,000 words or
   6 seconds; every loop that walks the input checks the deadline, and find/xargs/run-isolated
   nesting stops at 8 levels, so ordinary and accidental input decides in about 6 seconds. The
   hook timeout (10 seconds when this was written, 30 since #13614; see the residuals) allows the call; crafted input on a heavily loaded host can still reach it,
   which is the adversarial non-goal above).
   A seat writes git in its mutation sandbox only through `bash scripts/soleur-sandbox.sh git
   <sandbox path> -- <subcommand> …`. The guard does not read past the `--`, so the verb carries the
   whole policy: the path's VALUE (an allocated sandbox: name, owner marker, directly under a scratch
   base, no symlink, `.` or `..` component); an allowlist of local subcommands (init with only `-q`,
   add, commit, status, diff, log, show, rev-parse, ls-files, restore, checkout, reset, rm, mv, apply,
   stash, branch, tag, switch, cat-file), so no remote, config, worktree, clone or alias; no
   output-file options; the sandbox's own `.git` pinned with `GIT_DIR`/`GIT_WORK_TREE` (a gitfile, a
   symlinked `.git` or a linked worktree is refused); `protocol.allow=never`, no hooks, no fsmonitor,
   and no inherited git location, exec or editor variables. Review round 2 showed an exemption keyed
   on how the command spells the path (`"${SBX:?}"`) admits `SBX=$PWD`, `/..` suffixes and a `cd`
   that failed before `;`; round 3 showed a verb that checked only the starting directory still
   wrote other repositories through a gitfile, `core.worktree`, `config --file` and a local `push`.
   The sibling `run-isolated <sandbox path> -- <command>` verb runs a command, so the guard judges
   the words after its `--` like any command.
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
- A seat that mutates code works in an allocated sandbox and writes git there only through the
  allocator's `git` verb. A plugin consumer's repository has no `scripts/soleur-sandbox.sh`, so a
  review seat there cannot write git at all; it diffs with `diff -r` instead.
- Toolchains that keep their install or cache under `HOME` or the XDG directories fail under the
  prefix with an error naming `/dev/null/soleur-seat`: `uv` (measured: exit 2, cache init), mise
  shims with no absolute `XDG_DATA_HOME` (measured: exit 1), and by mechanism rustup, Go, corepack,
  asdf and Playwright's browser cache. The seat brief tells a seat to report "could not run", never a
  finding. A customer whose reviews need these sets an absolute cache variable for the session, or
  turns the guard off.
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
  any subagent a seat spawns, and the Monitor tool. git-history-analyzer is confined in every spawn,
  not only in review panels. Follow-up: decide scope by a marker set where the seat is spawned (#13435).
- **Hosted sessions.** The guard is off and seats hold the founder's installation token. Follow-up:
  give hosted report-only seats no write-capable token, then enable the guard with a prefix that keeps
  the hosted git hardening (#13434).
- **Customer credentials the prefix does not name.** A self-hosted customer's cloud, payment and
  database CLIs (`aws`, `kubectl`, `stripe`, `psql "$DATABASE_URL"`, `vercel`, `flyctl`,
  `wrangler`) read credentials from environment variables or files outside `HOME`'s known stores; the
  prefix moves `HOME` but does not unset arbitrary variables. Follow-up for this and the next item: #13442.
- **Credentials found without `HOME`.** OpenSSH finds `~/.ssh` through the user database, not
  `$HOME`, so `ssh`, `scp`, `rsync -e ssh`, `ansible` and deploy scripts that call them still log in
  with a key on disk (the prefix blocks ssh only for git, via `GIT_SSH_COMMAND=false`). A `~user/`
  path also expands through the user database. On macOS and Windows gh's keyring is not reached over
  D-Bus; whether the prefix closes it there is not measured.
- **Unlisted launchers and clients:** `watch`, `script -c`, `parallel`, `tmux`, `systemd-run`,
  `strace`; `rsync`, `socat`, `openssl s_client`, `/dev/tcp`; `docker push`; package managers and
  inline interpreter code (`npx`, `npm`, `node -e fetch(…)`, `python3 -c`); `awk`/`perl` `system()`.
  With the prefix most of these reach the network without a host login, except over ssh (above).
- **git spellings:** `git -c alias.x='!…'`, `-c include.path=…`, `remote add -f`, `archive --remote`;
  arithmetic in `[[ ]]` or `let` runs a substitution. Follow-up for these and the two
  items below: #13436.
- **Reassignment forms the guard does not parse:** `printf -v`, `read`, `mapfile`, `declare -n`,
  `unset $(…)`.
- **Lexer gaps** shared with the destructive-command guard: a command hidden in a function body or a
  `coproc` (`function f { gh …; }; f`), brace expansion as the command name.
- **A script that resets its own environment** (`env -i HOME=…` inside a repo script) runs its
  children with whatever `HOME` it names; under the prefix that is the dead path unless the script
  hard-codes another.
- **Repository config runs programs.** git honours commands named in a repository's own config:
  `filter.<x>.clean`, `gpg.program` with `commit.gpgSign`, `diff.external`, textconv and merge
  drivers, `trailer.<t>.command`. A seat can write a sandbox's `.git/config`, and the sandbox `git`
  verb then runs those programs (measured: a clean filter on `add`, a gpg program on `commit`). The
  verb pins hooks, fsmonitor and signing on the command line, not every driver. The guard denies
  `git grep -O`, `difftool` and `hook`. Follow-up: an allowlist of the config the verb accepts (#13436).
- **The sandbox verb is loaded from the tree under review.** Seats run `scripts/soleur-sandbox.sh`
  from the checkout, so a PR that edits it edits the confinement its own review runs under, and in a
  consumer repository a file of that name is that repository's script, not this one. The
  plugin-root ratchet exempts a root-anchored `scripts/` operand for this reason. Follow-up: ship the
  verb inside the plugin and drop the exemption (#13435).
- **Server-side plugin-loading agents keep the guard on.** `SOLEUR_DISABLE_REVIEW_SEAT_GUARD` is set
  only for Concierge sessions. A scheduled agent spawned with the plugin loaded keeps the guard, and if
  it spawns a review seat, the prefix's `GIT_CONFIG_COUNT=1` replaces the command-scope git hardening
  (`core.hooksPath`, `core.fsmonitor`, `safe.bareRepository`) in that seat's calls: the reason D4 gives
  for turning the guard off in hosted sessions, here with the opposite result. Whether any of those
  agents spawns a review seat today is not measured. Follow-up: reset the helper through
  `GIT_CONFIG_PARAMETERS` so the pin survives (#13434).
- **A checkout's persisted token.** `actions/checkout` defaults to `persist-credentials: true`, which
  stores the workflow token in the checkout's own `.git/config` (`http.<url>.extraheader`). The prefix
  does not touch repo-local config, so a repo script a seat runs by its literal path can fetch or push
  with that token; the guard denies `git push` only as the seat's own command. Follow-up:
  `persist-credentials: false` in the `soleur:schedule` templates (#13442).
- **The harness timeout.** The guard is registered with a 30 s timeout in `hooks.json` and
  `antigravity-hooks.json` (10 s before #13614): a harness kill is not a decision; 30 s keeps the 6 s deadline well inside it.
- **Scripts that write production on no arguments** beyond the five gated here (at least eight
  ungated, about fourteen that depend on repo state). Follow-up: `--apply` on each plus a lint that
  fails CI on a new ungated writer (AP-025), #13433.
- **The guard must be loaded to run** (added 2026-12-10). A plugin root older than the guard, a root
  pulled after session start, or a harness that sends no `agent_type` runs seats with no guard. From
  this commit on, the review's canary probe seat (the run-time check) and `seat-guard-preflight.sh`
  (which compares the loaded root's hook registrations against `origin/main`) detect it before the
  panel spawns, and the review aborts its seat phase. A session whose loaded root predates this
  commit is not covered; preventing a stale root is #13904.

## Verification

`plugins/soleur/test/review-seat-guard-hook.test.sh`: the captured envelope with the verbatim
incident command; must-pass rows for everyday seat syntax (`[`, `find .`, the sandbox allocator and
its `git` verb, `${CLAUDE_PLUGIN_ROOT}` scripts, git config and branch reads); one deny row per member
of every marked name list (unmarked ones, such as shell long options, get hand rows), with a completeness check over every `# @list:<prefix>` case arm that reds when
the hook gains a member without a row or a list loses its marker;
bound rows on a step budget (a test-only CLI-environment seam), so they decide alike on a fast or a
loaded host, with cap rows pinned to their reason text; mutants M0-M48, each proven to land and to
turn a target row red with a decision (a time-bound red counts only where expected); and runtime rows for the
prefix, each paired with a positive control that differs only in the mechanism, on a synthesized
home where the host may lack a login (credential files, a global helper, the dead paths, a
repo-local helper, git over ssh, the keyring token where the host has one).
`tests/scripts/test-soleur-sandbox.sh` covers the `git` verb: it runs inside a sandbox and drops an
inherited `GIT_INDEX_FILE`; a sandbox with no `.git` runs no git; it refuses global options, a
non-sandbox path, the live checkout, a gitfile, an output-file option and each remote, config,
worktree, clone and alias form, and a victim repository is unchanged after all of them.

The operator can turn the guard off with `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` (exactly `1`; a
session restart is needed, because the hook reads the CLI process environment, not the seat's).

## Addendum — 2026-12-20 (#14415)

**Conditional on merge and exact-final-head proof.** This addendum records the OpenCode implementation and its evidence boundary; it does not claim delivered coverage before the enhanced preflight and fresh direct shell and execute canaries pass on that exact head in the proven credential-free isolated session. Until then, the PR remains a draft and the earlier OpenCode absence statement remains the operating status. The earlier text is retained verbatim as history.

1. **Exact authority, not name inference.** The resolved-plugin-root `opencode/opencode.json` carries ordered guards and exact path-derived/canonical identity tuples plus reviewed built-ins. `build` and `plan` are main; `general` and `explore` are non-review; `compaction`, `title`, and `summary` are hidden internal non-review. Only the canonical engineering review subset and `soleur:engineering:research:git-history-analyzer` receive review scope. `defaultPolicy` is `deny-unclassified`. Fresh pairwise validation covers the runtime document, canonical walk, independent manifest, hooks, scripts, built-ins, and live registry before every shell or execute classification. Valid extra custom registry IDs remain unclassified and default-deny when they call; registry bounding is not a sandbox.
2. **Shell and execute are separate.** Verified main and known non-review shell calls retain first-decision-wins and receive no `agent_type`. Exact review shell calls carry canonical `agent_type`, evaluate every generated guard, and aggregate `deny > ask > allow` in canonical order, with arriving deny preserved. Top-level `execute.before` independently applies the same fresh classification: exact review identities receive structured `Tool.Error` (wire `error.type`: `tool.execution` on OpenCode v2.6.6) `RS-EXECUTE`; unknown, malformed, invalid, or stale authority receives `GUARD_RUN_FAILURE`. Verified non-review execute behavior and nested-tool hooks are unchanged, shell workdir and non-empty command publication remains capture-only, and JavaScript never enters Bash guards. Non-review execute is not a sandbox.
3. **Evidence before panel.** Enhanced `SEAT_GUARD_ACTIVE coverage=opencode-runtime` requires trusted independent authority, strict live-registry tuples, and a proven supported execute surface. Every batch additionally requires fresh direct shell `RS-PREFIX` and execute `RS-EXECUTE` records with `executed:false` on the same exact head/config/authority/registry digests. Legacy, reference-none, INACTIVE, DISABLED, stale, missing, unreadable, printed, reply-only, classifier-only, static-only, earlier-head, mismatched, and unsupported-seat evidence aborts. Raw export is filtered fail-closed and transiently inspected; persistent evidence uses an independent CSPRNG ID and only the minimized L3 fields, never raw identifiers, cwd, prompts, credentials, free-form terminal messages, or unrelated content. Ledger rows 32 and 34 are conditional `downgraded`, not unconditional `bind`; row 33 remains distinct capture-only `bind`.
4. **Residuals are unchanged.** Hosted-session disablement, name-scope limits, customer and unlisted credential stores, launchers and clients, parser and timeout limits, repository-config programs, persisted tokens, production writers, stale roots, upstream drift, and every other residual above remain in force. This addendum creates no new ADR or C4 relationship and no universal credential-inaccessibility or scope-parity claim. Recovery from invalid or stale authority is trusted-source regenerate → reinstall → restart → enhanced preflight and both canaries; vendored enhanced coverage remains `authority-unverified` without independent `--authority-root` or `--expected-authority-digest`.
