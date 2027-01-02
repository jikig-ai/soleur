# Claude Code Hooks

PreToolUse hooks enforce AGENTS.md rules and constitutional guards. They also
emit **rule-incident telemetry** so the repo can tell which rules earn their
keep (see
`knowledge-base/project/plans/2026-04-14-feat-rule-utility-scoring-plan.md`).

## Hook contract

Every hook reads a JSON envelope from stdin, decides allow/deny, and (for
denies) emits a `hookSpecificOutput` payload then `exit 0`:

```bash
jq -n '{hookSpecificOutput: {permissionDecision: "deny", permissionDecisionReason: "BLOCKED: ..."}}'
exit 0
```

Claude Code reads that JSON from stdout and blocks the tool call. Any deviation
from this shape is treated as a pass-through.

A hook that decides on the TEXT of a git message (`case "$out" in *"not a git repository"*`) runs that
git call under `LC_ALL=C`: a translated git otherwise reports a non-repository cwd in its own language,
the English match misses, and a routine commit is denied (#10696, found by the final verification pass).

### The third disposition: rewrite (ADR-162)

The two sentences above described the contract completely until #7165. A
PreToolUse hook has a **third** disposition available to it — it may **rewrite
the tool input** and let the call proceed:

```bash
jq -c --arg new "$NEW" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",updatedInput:(.tool_input | .command = $new)}}'
exit 0
```

This is not a pass-through and it is not a decision. It is a third disposition alongside
allow and deny, and it is deliberately narrow:

- **Exactly one hook in this directory may do it.** Two rewriters for the same
  call have undefined precedence and one rewrite is silently discarded. Enforced
  by a one-entry allowlist in `hookeventname-coverage.test.sh`.
- **A rewriter never emits `permissionDecision`**, at any depth. An `allow`
  would bypass the permission system for every call it touches.
- **`updatedInput` REPLACES `tool_input`; it does not merge.** Build it from the
  whole object. Emitting only the changed key silently drops `timeout`,
  `run_in_background`, `description` and `sandbox`.
- **A sibling's `deny` still wins**, and permission rules match the **original**
  command — so a rewrite can neither dodge a deny rule nor satisfy an allow one.

Today the sole rewriter is `grep-rewrite.sh`. Full clause list and the probe
evidence: [ADR-162](../../knowledge-base/engineering/architecture/decisions/ADR-162-pretooluse-hooks-may-rewrite-tool-input.md)
and [UPDATED-INPUT-PAYLOAD-SHAPE.md](./UPDATED-INPUT-PAYLOAD-SHAPE.md).

## Parsing hook input

**That stdin envelope is model-controlled and untrusted** ([ADR-156][adr155]).
It is assembled from the model's own tool-call output; nothing a hook can see
validates it. Parse it with the shared extractor — never by hand, and never with
`eval`:

```bash
# shellcheck source=lib/hook-input.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"   # FAIL-HARD

INPUT=$(cat)
if ! hook_parse_input "$INPUT"; then
  hook_input_report "<hook-basename>"
  hook_input_should_ask && { hook_input_emit_ask "<hook-basename>"; exit 0; }
  exit 0
fi
CMD="$HOOK_CMD"          # also: HOOK_TOOL_NAME HOOK_CWD HOOK_SESSION_ID HOOK_FILE_PATH
```

`HOOK_CWD` falls back to `DEVIN_PROJECT_DIR` → `CLAUDE_PROJECT_DIR` → `$PWD`
when the envelope carries no `.cwd` — Devin's PreToolUse envelope omits it
(envelope-capture §5), and hook processes run with PWD at the project root.

`hook_parse_input` also exports **`HOOK_TOOL_KIND`** — the wire name normalized
to its Claude kind via `lib/hook-tool-kind.sh` (`exec`→`Bash`, `write`→`Write`,
`edit`→`Edit`, `ask_user_question`→`AskUserQuestion`, `run_subagent`→`Agent`,
`skill`→`Skill`; unmapped names pass through). `HOOK_TOOL_NAME` stays byte-exact
for telemetry. **New hooks that gate on tool identity must test
`HOOK_TOOL_KIND`, never `HOOK_TOOL_NAME`** — under Devin the wire names are
lowercase, so a `HOOK_TOOL_NAME == "Bash"` gate is a dead gate (measured;
issue #8205, ADR-223). Devin dispatch lives in `.devin/config.json`, and every
registry registration must carry a row in `.claude/hooks/devin-dispositions.tsv`
— `devin-matcher-parity.test.sh` enforces both.

`hook_parse_input` returns 0 only when the document parses **and** every
contracted field is a string; the values are then byte-exact. Any other outcome
returns 1 and classifies via `HOOK_INPUT_REASON`. **The return code is
normative; the reason is diagnostic.** The enum:

| reason | meaning | whose fault |
|---|---|---|
| `empty` | jq exited 0 having emitted nothing — there was no document | nobody's |
| `baddoc` | jq rejected the document — **rc 5 only**: malformed, truncated, lone surrogate. Also raised when a COMPLETE record is emitted and jq exits 5, i.e. a valid envelope followed by trailing garbage | the payload |
| `nonobject` | the document parsed but its root is not an object, so no contracted field could exist | the payload |
| `nonstring` | the root IS an object but a contracted field is not a string — the attack signature | the payload |
| `separator` | a value carried the record separator and raised the field count | the payload |
| `multidoc` | two or more concatenated documents. jq is a stream processor, so it ran the program once per document and emitted an exact multiple of 6 slots with rc 0 | the payload |
| `jq_missing` | `jq` is not on PATH | the environment |
| `internal:rc<N>` | jq exited non-zero with any code **other than 5** — 3 (our program did not compile), 2 (usage/system error, e.g. a write failure), 128+n (killed by a signal: OOM, SIGSEGV). `N` is the literal code | ours |
| `internal:count` | our program emitted a partial record with a clean rc | ours |
| `internal:kind-lib` | `hook_tool_kind` was not defined at call time — `lib/hook-tool-kind.sh` missing or unsourced; every kind-normalized gate would silently disarm without this hard stop (#8205) | ours |

`empty` and `baddoc` were a single `unparseable` until #7275, and `internal:*`
was a single `internal` whose rc-3 arm was unreachable. Both splits exist so a
BROKEN HOOK is never reported as the model having sent junk — that collapse is
how a broken gate hides behind a plausible payload class. The `internal:` prefix
is deliberate: `hook_input_report` keys telemetry on `${reason%%:*}`, so the
detail rides along without creating new aggregation keys.

**The polarity is load-bearing.** `baddoc` is reached ONLY on jq rc 5, and every
other non-zero code defaults to `internal:rc<N>` — not the other way round. A
first revision of #7275 enumerated *our* faults and let the residue default to
*theirs*, which reported a usage error, an exec failure and an OOM kill as the
model having sent junk: the same collapse #7275 exists to close, one code over.
On a surface where a wrong answer disarms a guard, over-paging an engineer is
recoverable and a broken gate hiding behind a plausible payload class is not.

**What this enum does NOT cover.** An empty object `{}` reaches five empty
strings through the `ok` arm and returns 0 — the same observable state as the
`null` root that `nonobject` catches. That is deliberate, not an oversight:
`A4` in the contract suite asserts that absence, null and empty are legitimate
and must still pass, and a minimal Read-shaped payload is all-empty by the same
measure. A CONCUR gate rejected filing this as a deferred scope-out — one
envelope serializes one tool call, so `{}` means no command was supplied and
there is nothing for a guard to match. The full reasoning, including why
requiring a non-empty `tool_name` was rejected on measured evidence, is at the
`SCOPE` block in `_HOOK_INPUT_JQ`.

Four rules, each of which was a real defect in #7164:

1. **Source it fail-hard.** No `|| true`, no `|| :`, no `2>/dev/null`. A
   fail-soft source leaves `hook_parse_input` undefined, the hook dies at the
   call under `set -e`, prints nothing, exits non-zero — and the tool proceeds.
2. **The `exit` lives at the call site**, never in the library. A sourced
   library that exits terminates its caller invisibly, is untestable without a
   subshell, and silently no-ops inside `$( )` or a pipeline.
3. **Never coerce a non-string.** Coercion (`tojson`) closes the code execution
   and leaves every anchored guard evaded — `["git","stash"]` matches no guard
   regex. Same for scrubbing: a normalized value is a *different* value than the
   matcher was written against.
4. **A hook that cannot parse its input asks** ([ADR-157][adr156]). It never
   continues silently and it never denies.

`guardrails.sh` is the **designated responder**: it emits the `ask`, the other
19 report and exit 0, so a persistent fault produces one prompt per tool call
rather than 19. That makes `guardrails.sh` load-bearing for the others, and
`hook-input-contract.test.sh` asserts against `.claude/settings.json` that every
tool triggering a migrated hook also triggers `guardrails.sh`.

`SOLEUR_DISABLE_HOOK_INPUT_ASK=1` suppresses **escalation only** — parsing, the
type assertion and the telemetry still run. It is the in-band escape hatch if
the posture ever proves noisy.

### Verifying the fault path end to end

One command, no SSH, no dashboard. It proves both halves: the operator is told
**synchronously** (the `ask`), and the fault reaches the surface a human reads
**later** (the aggregate counter).

```bash
R=$(mktemp -d -t soleur-run.$$.XXXXXXXX)  # signed root: reapable if the rm -rf is missed (#10017)
cp AGENTS.md AGENTS.rules.md "$R/"          # the aggregator resolves rules from this root
printf 'not-json' | INCIDENTS_REPO_ROOT="$R" bash .claude/hooks/guardrails.sh \
  | jq -r '.hookSpecificOutput.permissionDecision'          # -> "ask"
INCIDENTS_REPO_ROOT="$R" bash scripts/rule-metrics-aggregate.sh --dry-run \
  | jq '.summary.hook_input_fault_count'                    # -> 1
rm -rf "$R"
```

The `cp AGENTS.md AGENTS.rules.md` line is load-bearing and was **missing from
the original plan's version of this probe**: `INCIDENTS_REPO_ROOT` is read by
*both* the incident emitter (for the ledger path) and the aggregator (for the
rule corpus), so a bare `mktemp -d` makes the aggregator exit 2 with
`AGENTS.md not found` and the count comes back empty. The probe reported a
failure that was its own, not the code's — the same "declared-verifiable but
never executed" gap that #7164's `@sh`-is-safe comment belongs to. Corrected
here after running it.

### `git-commit-secret-scan` target resolution (#10609)

The hook scans the repository a `git commit` **targets**, not the one the hook process happens
to run in. `lib/commit-target-roots.sh` lexes the command with
`plugins/soleur/hooks/lib/shell-argv.pl` (a runtime dependency) and collects every literal
`cd` / `pushd` / `git -C` / `env -C` path, looking through any launcher in front of `git`
(`timeout`, `sudo`, `nice`, `xargs`, `rtk`, `flock`, ...) rather than keeping a launcher table.
It scans the union of those repositories plus the cwd-derived and payload-`cwd` roots. A target
it cannot read statically is **denied**, with a repair that matches the cause: `$VAR`, `$(...)`,
`~`, `cd -`, a glob, more than 32 targets, launchers nested more than 32 deep,
`GIT_DIR=` / `GIT_WORK_TREE=` / `GIT_INDEX_FILE=` / `GIT_COMMON_DIR=` (inline, after `env`, or
via `export` / `declare`), `--git-dir`, `--work-tree`, `-c core.worktree=` / `core.bare=`
(also `--config-env`), `chroot` / `nsenter`, a shell that reads its script from stdin (heredoc,
here-string or pipe), a launcher that takes the command as one string (`flock -c`, `su -c`,
`ssh`, ...), more than 8 command words behind one unmodelled launcher, more than 500 walker steps in one record, a script held in a variable that `bash -c` or `eval` runs, and a path that does not
exist yet in a command that also creates paths (run the creating command as its own call first).
In a command with a loop or a function every refusal is kept, because its text order is not its
run order; in a straight-line list a refusal after the last commit is dropped.

When the scanner's own tooling is unavailable the hook denies, and the text says so: a missing
helper library denies every strict `git commit` and every loose form that carries an option or a
quoting character; a missing perl or lexer denies a command that names a directory (`cd`, `-C`,
`env`, ...), that stages and commits in one call (`git add ... && git commit`, `commit -a`, a pathspec
commit) or is a loose `git ... commit` form, while a plain `git commit -m x` with none of those
tokens is still scanned against the real index. Without perl the lexer cannot run, so ONLY a single simple
`git commit` (plain flags, `-m "<text without a dollar sign, backtick or backslash>"`, no pathspec, no chaining) is
scanned unread; anything else is a `tooling` deny (so a heredoc message or a pathspec commit is denied there until perl
is installed, and the repair names `git add -u` / the staged-list check for `-a` and `--` commits). Where perl exists
every strict commit is lexed, and a message the lexer cannot parse now denies a plain commit too. There is no
override variable.

Accepted residuals (the threat model is a fallible cooperative agent, not a hostile one): a
`git` or `commit` word spelled with quoting inside the word (`g''it`, `git com''mit`) or built
from an expansion (`"$GIT" commit`, `c=commit; git -C A $c`); a commit that runs later (`trap`,
an alias, a stored string run as `$cmd`, `git -c alias.ci=commit ci`); `git commit-tree`;
`git submodule foreach`; `xargs -I@` placeholders; creators the walker does not know (`./setup.sh`,
`gh repo clone`) and an existing empty directory that the command turns into a repository;
a stdin-fed shell BEHIND a launcher (`sudo bash <<EOF`), launchers that take a command string or a chdir option the walker does not know (`tmux new-session`, `at`, `python -c`, `mise -C`, `yarn --cwd`, `direnv exec`, `systemd-run -p WorkingDirectory=`); `CDPATH`, a symlink-vs-logical `cd`, `GIT_CONFIG_COUNT` / `GIT_CONFIG_PARAMETERS`, `read` / `printf -v`
into `GIT_DIR`, and a `GIT_DIR` exported by an earlier call. A `git commit` into a repository that has no
`.gitleaks.toml` is skipped with a bypass row, as it always was. On a harness whose hook payload
carries no `cwd` (Devin), a plain `git commit` after a separate `cd` call is scanned against the
process cwd only: name the repository as a literal path (`git -C /abs/path commit`) there.
Sessions anchored at the bare-root mirror pick the fix up after
`worktree-manager.sh sync-bare-files`. Rationale: ADR-157 addendum (2026-10-21).

### `git-commit-secret-scan` would-be index (#10696)

A command that stages and commits in one call (`git add -A && git commit`, `commit -a`, `commit -am`,
`commit -- <path>`) used to be scanned against the index as it was BEFORE the command ran, so a secret
in the working tree passed unscanned. The hook now builds the index the commit will record:
`lib/commit-target-roots.sh` records the command's own staging, and `lib/commit-index-sim.sh` copies
the real index to a temp file in a 0700 directory, replays the staging onto the copy (an exact replay
of the literal `git add` words when the directory is proven, else the superset `git add -A`), and runs
the scan with the copy and a quarantined object directory exported. With a proven directory only that
directory's repository is simulated and any other repository (the hook's cwd, the payload cwd) is
scanned against its real index. Nothing in the real index content, listing or git directory or in the
working tree is written (an existing object's mtime may be refreshed). The whole simulation and scan
share one 30 s deadline.

Every failure of the simulation **denies** (rule id `git-commit-secret-scan-sim-deny`, row text
`mode=... cause=...`) and never bypasses, because the harness's own hook timeout is non-blocking. The deny
text names a retry that fits the command: for `commit -a`, run `git add -u` as its own call and commit
again WITHOUT `-a`; for a pathspec commit, `git add <paths>`, check `git diff --cached --name-only`, and
commit WITHOUT the paths; otherwise `git add <paths>` as its own call, then the commit. A real finding keeps
the rule id `git-commit-secret-scan` (row `mode=... cause=finding`). Staging the replay cannot reproduce is
refused (`config-refused`): `-c` keys under `core. filter. diff. attr. include. includeif. add. apply. submodule.
alias.`, `--namespace`, `--attr-source`, an environment variable outside the allowlist (`LC_*`, `LANG`, `LANGUAGE`,
`TZ`, `TERM`, `NO_COLOR`, `CI`, `GIT_AUTHOR_*`, `GIT_COMMITTER_*`, `GIT_EDITOR`, `GIT_PAGER`, `GIT_TERMINAL_PROMPT`,
and by exact name `HUSKY`, `HUSKY_SKIP_HOOKS`, `LEFTHOOK`, `LEFTHOOK_EXCLUDE`, `SKIP`, `PRE_COMMIT_ALLOW_NO_CONFIG`) on a
staging command or exported earlier (also `set -a`), `env -i`, `exec -c`, `sudo` / `setpriv` / `bwrap` / `systemd-run`
in front of it, and an inline alias definition on any git record of a committing command; content from outside the
working tree (`update-index --add/--cacheinfo/--index-info`, `apply --index/--cached/--3way`) is denied
`stage-unsimulable`. A path whose `diff` attribute hides its added lines (`-diff`, or a driver name) is re-scanned
from its raw staged blob.
The contract, the cause table and the residuals are indexed in
[ADR-301](../../knowledge-base/engineering/architecture/decisions/ADR-301-scan-the-would-be-index-of-a-chained-git-commit.md).

Accepted residuals (the threat model is a fallible cooperative agent, not a hostile one): what an
EARLIER command in the same call changes (a producer, `sed -i` or `prettier --write` before `commit -a`,
an edit of `.gitignore`, config or attributes, a `git mv` that moves a modified file out of a path-keyed allowlist,
a `git stash pop` that brings never-committed content); a script or wrapper that runs `git add` inside, and
user-config aliases; the raw-byte scan (a clean filter or Git LFS may record bytes the simulation never saw);
checkout, stash, read-tree, cherry-pick, merge, revert, am, restore, mv and rm (they take the superset);
a SIGKILL that leaves a 0700 temp directory behind (swept by the next simulation when it carries the marker and is
older than 60 minutes); a concealed commit word (`git com""mit`, `c=commit; git $c`) after a staging command; a hung
read-only git call outside the deadline; other tools that stage (an IDE); and a harness that sends no payload cwd
(Devin), where a bare `git add a && git commit` takes the superset (a `cd /abs &&` or the same absolute `-C` still
proves the directory). INT / TERM end the hook with 130 / 143, which the harness treats as non-blocking.

### `brand-hex-commit-gate` target resolution (#10793)

The brand-hex gate reads which repositories a commit targets from the command text, through the same
`lib/commit-target-roots.sh` as the secret scan, so `cd <worktree> && git commit` and `git -C <worktree> commit`
run from a `core.bare=true` root are scanned against the worktree's staged files. Its trigger is the strict
`git commit` regex plus a loose both-words test that the lexer must confirm. Unlike the secret scan, a target the
text does not name literally (a variable, glob, `~`, `GIT_DIR`, `--git-dir`, no perl with a moving target, a
missing lib) warns on stderr, records a `bypass` row (`target undeterminable: <kind>`) and allows; it never
denies or asks, because a skipped brand-colour scan carries no secret-leak blast radius. It does not use
`lib/commit-index-sim.sh`, so a same-command `git add X && git commit` is still judged against the pre-command
index (follow-up, ADR-301).

### Scope of the mandate

**Mandatory** for hooks on the `Bash` matcher and for blocking write guards —
the 21 hooks that can change whether a tool call proceeds:

`guardrails` · `cla-signed-author-gate` · `context-reviewed-gate` ·
`follow-through-directive-gate` · `prod-write-defer-gate` ·
`ship-kb-archive-gate` · `ship-net-issue-flow-gate` · `ship-operator-step-gate` · `ship-cmo-content-gate` · `ship-runbook-ssh-gate` ·
`ship-soak-followthrough-gate` · `ship-unpushed-commits-gate` ·
`background-poll-prefer-monitor` · `brand-hex-commit-gate` ·
`doppler-secrets-delete-redirect` · `git-commit-secret-scan` ·
`kb-domain-allowlist-guard` · `no-memory-write` · `pre-merge-auto-close-scan` ·
`pre-merge-rebase` · `worktree-write-guard` · `iac-plan-write-guard`

**Also mandatory, as a separate class** — the *third disposition*
([ADR-162](../../knowledge-base/engineering/architecture/decisions/ADR-162-pretooluse-hooks-may-rewrite-tool-input.md)):

`grep-rewrite`

A rewriter consumes the same untrusted envelope and is bound by the same trust
boundary, but two of the twenty-one's properties do not apply to it **by
construction**, so it is classified rather than folded into the list above:

- It does not call `hook_input_should_ask`. Asking is the designated
  responder's job, and a rewriter's failed parse costs a missing
  *optimization*, not a missing safety check — escalating would spend an
  operator prompt on a non-event.
- It is **not** silent on stdout. Emitting `updatedInput` is the entire point;
  the twenty-one are asserted to emit nothing unless they are the responder.

Everything else still binds: fail-hard `source`, a real parse gate, a recorded
fault, and `exit 0` on every payload class. `hook-input-contract.test.sh`
asserts the set closure over **both** lists (A18) and holds each rewriter to
those four properties plus the one that separates the classes — it must
actually emit `updatedInput` (A18b). Without that last one the classification
would be an escape hatch: measured, a well-behaved *guard* satisfies the other
four, so listing one here to silence A18 would otherwise cost nothing.

**Not yet migrated** — 10 hooks, in two groups. All remain bound by ADR-156
clause 1 (no `eval`), which the contract test enforces repo-wide.

*Genuinely advisory* (6) — they emit no `permissionDecision` at all, so a
mis-parsed field costs a hint rather than a guard. **A shared "advisory"
blanket is not a reason**, so each carries its own, and two of them are
deliberately uncomfortable:

| Hook | Why it stays exempt |
|---|---|
| `agent-token-tee` | Reads an entire `.tool_response.*` family the extractor does not model at all. Migrating it is not a slot widening but a second contract. |
| `docs-cli-verification` | Emits a reminder string only. Every field it reads is used for prose, never for a path test or a decision. |
| `pencil-collapse-guard` | Advisory in its output, **but it restores a file from git** on a `filePath` it does not type-assert. Eyes open: the write is bounded by `git checkout` semantics on a path that must already be tracked, so a non-string yields a failed checkout rather than an arbitrary write — but this is the weakest of the six and it should migrate first among them. |
| `phase-surface-hint` | Pure stdout hint keyed on the phase; reads no attacker-influenced path. |
| `skill-context-queries` | Emits suggested queries; a mis-parsed field produces a worse suggestion, never a different decision. |
| `skill-invocation-logger` | Appends a log line. Worst case is a malformed log entry, and the line is already treated as untrusted text downstream. |

*Not a bash hook at all* (1) — and absent from both lists until #7173 caught it,
which is how an exemption list becomes silent residue:

| Hook | Why it stays exempt |
|---|---|
| `security_reminder_hook.py` | A **PreToolUse hook on the `Edit` matcher**, so it is inside ADR-156's scope, but it is Python and cannot `source` a bash helper. It reads the same model-controlled envelope and is explicitly fail-open. Note it is also a **second telemetry writer**: its `emit_incident(…, cmd=…)` path has its own truncation and is not covered by the contract suite's no-payload-content assertion. Converging it needs a Python port of the extractor, not a migration. |

*Gating, but deferred* (4) — **these DO decide whether a tool call proceeds** and
are in ADR-156's binding scope. They are not exempt on principle; they are
blocked on two concrete things, and they are the priority set in the follow-up:

| Hook | Matcher | Emits |
|---|---|---|
| `durable-reminder-prefer-inngest` | `CronCreate` | `deny`, `allow` |
| `new-scheduled-cron-prefer-inngest` | `Write\|Edit` | `deny`, `allow` |
| `pencil-open-guard` | `mcp__pencil__open_document` | `deny` |
| `skill-security-scan-write` | `Write` | `deny`, `ask`, `allow` |

The blockers, **as measured** — two of the three originally written here were
wrong, and are corrected rather than deleted so the correction is legible:

1. **Every one needs a field the extractor does not publish** — `filePath`
   (camelCase), `.tool_input.skill`, `.tool_input.content`,
   `.tool_input.new_string`. `all(type == "string")` is a single shared status
   token, so publishing these widens the fixed-slot contract. That is exactly
   what ADR-157 rejected a variadic API to avoid, so it is a design decision,
   not a paste. **Still true.**
2. ~~Three of their matchers have no designated responder.~~ **Measured false —
   it blocks zero of the four.** The contract suite's A9 resolves coverage at
   the **tool** level, not by matcher-string equality: `Write` and
   `Write|Edit|MultiEdit|NotebookEdit` are different strings that both fire on a
   Write. `guardrails.sh`'s covered set is `Bash Edit MultiEdit NotebookEdit
   Write`, so `skill-security-scan-write` (`Write`) and
   `new-scheduled-cron-prefer-inngest` (`Write|Edit`) already have a responder.
   `CronCreate` and `mcp__pencil__open_document` carry **exactly one hook each**,
   so "election" there is degenerate — a data change, not a mechanism.
3. ~~`durable-reminder-prefer-inngest`'s booleans block it.~~ **Measured false.**
   That hook already performs a `has()`-guarded, `//`-avoiding boolean read, with
   an in-source comment distinguishing *absent* from *present-and-false*. Its
   booleans are type-safe today; its only unprotected field is
   `.tool_input.prompt`, a string.
4. **NEW, and the one that actually blocks the design.** Widening the shared
   status token into per-slot flags — the obvious fix for (1) — makes an
   `allow`-vs-`ask` collision reachable **for the first time**. On a Write
   carrying a non-string `.tool_input.command`, `guardrails.sh` would fail its
   core group and ask, while `skill-security-scan-write` parses its own slots
   cleanly and emits its unconditional explicit `allow`. Claude Code's
   resolution order for two hooks emitting different decisions on one call is
   **unestablished**, and if `allow` wins it neutralises the responder's ask.
   Under today's single shared token both hooks fail together and both go
   silent, so the combination cannot arise. Establishing the order needs a live
   hook registration and a real permission prompt; per ADR-156 it must not be
   assumed.
5. **NEW.** The same decoupling creates a silent fail-open in the other
   direction: a non-string `.tool_input.content` would leave `guardrails.sh`'s
   core group clean (no ask) while `skill-security-scan-write` fails its own
   group and exits 0 — **Write allowed, scanner never ran**. That is ADR-157's
   explicitly rejected "fail open with a loud incident", and a regression
   against that hook's own current posture, which already asks rather than
   allows on both of its cannot-evaluate branches.

`skill-security-scan-write` is the sharpest of the four: it can emit an explicit
`allow`, which skips the permission prompt outright, and an array
`.tool_input.content` renders multi-line under `jq -r` so it matches no
HIGH-RISK pattern. `pencil-open-guard` is the clearest ADR-156 case — an `mcp__*`
matcher is precisely the "other tool shapes" whose envelope this repo does not
define — but it is one of the *harder* migrations, not the easiest, because it
needs the unpublished camelCase `filePath`.

Tracked in **#7173**.

### Reason classes on this side

The payload classes deny, and `jq_missing` plus the `internal:*` classes fail
**open, loudly**, because the repair for a missing `jq` is itself a tool call
that a deny would also block.

(A second, hand-ported harness tree once kept its own minimal in-place type
assertion against a different envelope and a different enum; that tree was
retired in ADR-245 / #8306, so there is no longer a second vocabulary to
disambiguate here.)

[adr155]: ../../knowledge-base/engineering/architecture/decisions/ADR-156-hook-stdin-is-model-controlled-and-untrusted.md
[adr156]: ../../knowledge-base/engineering/architecture/decisions/ADR-157-a-hook-that-cannot-parse-its-input-asks.md

## Incident telemetry (ADR-2)

Hooks call `emit_incident` **before** the deny payload to record one JSON line
in `.claude/.rule-incidents.jsonl`. This write is:

- **Side-effect only** — the CC hook response payload is unchanged.
- **Fire-and-forget** — every jq / flock call is wrapped in `2>/dev/null || true`,
  so a hiccup in telemetry never blocks the hook's actual decision.
- **flock-guarded** — concurrent hook invocations serialize on the file itself;
  `jq -c` emits one-line JSON so lines never interleave.

### API

```bash
# shellcheck source=lib/incidents.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/incidents.sh"

emit_incident "<rule_id>" "<event_type>" "<rule_text_prefix>" ["<command_snippet>"]
```

| Field | Meaning |
|---|---|
| `rule_id` | Stable slug from `AGENTS.md` (`hr-*`, `wg-*`, `cq-*`, `rf-*`, `pdr-*`, `cm-*`), a `guardrails-*` sentinel for constitution-only rules, or a hook-local id with no section prefix (`pkill-self-match-guard-readonly`, `context-reviewed-gate`) — counted by the aggregator under `non_corpus_counts`, never an orphan (#7853). |
| `event_type` | `deny` (hook blocked the action) or `bypass` (user used a skip flag). |
| `rule_text_prefix` | First ~50 chars of the rule's prose, for forensic context. |
| `command_snippet` | Optional: the full command (or file path) that triggered the event. |

`BASH_SOURCE[0]` is used to resolve the repo root — `$0` returns the caller of
the sourced file, not the library itself.

### Bypass detection

`detect_bypass "<tool_name>" "<command>"` returns a rule_id when the command
uses a known skip flag (telemetry-only, not block):

- `--no-verify`               → `cq-never-skip-hooks` (skip pre-commit/commit-msg hooks)
- `-c core.hooksPath=…`       → `cq-never-skip-hooks` (redirect hooks dir, commonly to /dev/null)
- `HUSKY=0`                   → `cq-never-skip-hooks` (disable Husky pre-commit)
- `--no-gpg-sign`             → `cq-never-skip-hooks` (bypass commit signing)
- `-c commit.gpgsign=false`   → `cq-never-skip-hooks` (bypass signing via inline config)
- `LEFTHOOK=0`                → `cq-when-lefthook-hangs-in-a-worktree-60s`

Deferred until the dataset shows it: `--force` on main, `--amend` after a
same-session deny.

`core.hooksPath`, `HUSKY=0`, `--no-gpg-sign`, `commit.gpgsign=false` added
2026-05-12 after a self-corrected anticipatory bypass; see
`knowledge-base/project/learnings/2026-05-12-anticipatory-hook-bypass-and-leader-substrate-cross-check.md`.

## Rotation

Four telemetry sinks under `.claude/` rotate via a shared helper at
`.claude/hooks/lib/log-rotation.sh`:

| Sink | Owner |
|---|---|
| `.claude/.rule-incidents.jsonl` | `lib/incidents.sh::emit_incident` (#2213) |
| `.claude/.skill-invocations.jsonl` | `skill-invocation-logger.sh` (#3122) |
| `.claude/.session-tokens.jsonl` | `agent-token-tee.sh` (#3494) |
| `.claude/.memory-backstop.jsonl` | `memory-backstop.sh` (#7166) |

### Per-write rotator (primary)

Each writer calls `rotate_if_needed "$file"` immediately before acquiring its
own write flock. The rotator:

1. Pre-checks size and mtime without holding a lock (>99% of calls exit here).
2. Acquires `flock -w 5 -x 9` against `$file`.
3. Re-checks inside the lock (TOCTOU defense — a peer writer may have rotated
   between the pre-check and the acquire).
4. `cat "$active" >> "$archive"` then `: > "$active"` — copy-then-truncate,
   NOT atomic-rename. Inode is preserved so concurrent writers' flocks remain
   valid; truncate is gated on cat success so disk-full leaves data intact.
5. `gzip -f "$archive"` outside the lock.

Defaults: 5 MB size threshold, 30-day age threshold, 5-second flock timeout.
Per-call override:

```bash
rotate_if_needed "$file" 1048576 7   # 1 MB / 7 days
```

Per-process env overrides:

| Var | Default | Purpose |
|---|---|---|
| `LOG_ROTATION_SIZE_BYTES` | 5242880 | Size threshold in bytes |
| `LOG_ROTATION_AGE_DAYS` | 30 | Age threshold in days |
| `LOG_ROTATION_FLOCK_TIMEOUT_S` | 5 | flock acquire timeout (seconds) |
| `LOG_ROTATION_DISABLE` | *(unset)* | Set to `1` to short-circuit all rotation |
| `LOG_ROTATION_UNIQ_SUFFIX` | `$(date +%H%M%S%N)` | Test-only collision suffix override |

On archive-write failure (disk full, permission denied), the helper preserves
the active file, removes the partial archive, and emits ONE stderr warning
per process — `[log-rotation] warning: failed to archive <path> ...`. Mirrors
the warn-once pattern in incidents.sh's detect_bypass/log-rotation block.

### Aggregator rotator (defense-in-depth)

`scripts/rule-metrics-aggregate.sh` retains its weekly `AGGREGATOR_ROTATE=1`
block. In steady state it sees an already-rotated empty file — its
`[[ -s "$INCIDENTS" ]]` guard skips quietly. Kept as a CI-side safety net for
operator scenarios where the per-write rotator never fires (long-idle
machines that never trigger a hook between aggregations).

All active and archived files are gitignored under wildcards
(`.claude/.rule-incidents*`, `.claude/.skill-invocations*`,
`.claude/.session-tokens*`, `.claude/.memory-backstop*`).

### Library API

```bash
# shellcheck source=lib/log-rotation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/log-rotation.sh"

rotate_if_needed <jsonl-path> [size-bytes] [age-days]
```

Always exits 0. Fire-and-forget — never blocks the calling hook even if the
helper itself errors.

## Hook roster

| Hook | Denies | Rule IDs emitted |
|---|---|---|
| `guardrails.sh` | 7 | `guardrails-block-commit-on-main`, `guardrails-block-rm-rf-worktrees`, `guardrails-block-delete-branch`, `guardrails-block-conflict-markers`, `guardrails-require-milestone`, `guardrails-filing-lexer-failure`, `hr-never-git-stash-in-worktrees` |
| `pencil-open-guard.sh` | 1 | `cq-before-calling-mcp-pencil-open-document` |
| `worktree-write-guard.sh` | 1 | `guardrails-worktree-write-guard` |
| `pkill-self-match-guard.sh` | 2 | `pkill-self-match-guard-readonly` (the `-f` arm emits none) |
| `browser-snapshot-credential-guard.sh` — **ships in `plugins/soleur/hooks/`**, not here, because `${CLAUDE_PLUGIN_ROOT}` resolves into the installed plugin and a script under `.claude/` never reaches a customer (#7947). Its suite lives here because `.claude/hooks/*.test.sh` is an auto-globbed suite path. | 1 | — (plain deny) |
| `destructive-command-guard.sh` — **ships in `plugins/soleur/hooks/`**, not here, for the same reason as the snapshot guard above (W2, #9601, ADR-277). A PreToolUse hook on `^Bash$` that lexes the command (vendored `lib/shell-argv.pl`) and **asks** before `terraform\|tofu destroy` / `apply -destroy` and a force-push or delete of a default branch, and **denies** a recursive `rm` of `/`, an ancestor of home or home itself (an ask for the working directory or an ancestor). Not decided, by design: obfuscation, a plain `terraform apply`, secret writes, SQL, non-Bash tools (Devin `exec`); it is a seatbelt, not a boundary. Hosted sessions disable it through `AGENT_ENV_OVERRIDES`. Its suites (`destructive-command-guard-hook.test.sh`, `destructive-command-guard-mutation.test.sh`, `shell-argv-parity.test.sh`) live in `plugins/soleur/test/`. | 1 | `recursive-delete-home`, `unresolved-cd-before-destructive` (deny), `recursive-delete-workdir`, `infra-destroy`, `default-branch-force-push`, `unparsed-wrapper`, `wrapper-depth` (asks); input the guard cannot check in full asks under `command-not-parsed`, `envelope-unreadable`, `lexer-empty`, `bound`; a clock-only trip on a command where nothing matched (the hook's 6 s deadline or the parser's 2 s alarm, no size cap tripped), or a check process that failed while resolving a path (unless a rank-2 `recursive-delete-home` deny was found; this overrides rank-1 matches, including `unresolved-cd-before-destructive`), denies under `bound-deadline` with the tail "Send the same command again once, unchanged; if it is refused this way again, split it into smaller commands and send them one at a time, in their original order, stopping at the first one that fails. Split only where parts are joined by && or ; or a line break that does not end in a backslash, never inside quotes, brackets, a pipe, an \|\| list, a loop, an if, a case or a heredoc. Start every part with cd to the literal absolute path of the directory it would have run in under the original command, followed by &&, never a relative cd. Do not split where a later part uses a variable, export, function or shell option that an earlier part sets, and do not copy or move such a line into another part. If you cannot split it this way, or the parts are refused too, stop and report the task as blocked, saying which parts already ran.", followed by the person's part every reason carries (run it in their own terminal, the `SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1` kill switch, and the issues URL to report a wrong flag); a missing dependency asks under `guard-degraded-jq-missing`, `guard-degraded-perl-missing`; when `jq` cannot build the output, `guard-output-fallback` keeps the decision (a deny stays a deny) |
| `review-seat-guard.sh` — **ships in `plugins/soleur/hooks/`** (#13331, ADR-339). A PreToolUse hook on `^Bash$` that decides only inside a `soleur:engineering:review:*` subagent or `git-history-analyzer` (envelope `agent_type`) and **denies** any call that does not begin with the credential-strip prefix (which moves `HOME`, the XDG dirs and the D-Bus address to a dead path and resets git's credential helpers), reaches a named network or credential client or a remote git verb, runs a shell or interpreter on a variable, globbed, stdin or non-`.sh` operand, changes a prefix variable or drops it (`env -i`, `exec -c`), writes git (a seat's sandbox git goes through `scripts/soleur-sandbox.sh git`, which checks the path), or is only `cd`; the rule list and its spellings are in the hook header. Never asks inside a seat (a deferred call ends the subagent). Hosted sessions disable it through `AGENT_ENV_OVERRIDES`. Suite: `plugins/soleur/test/review-seat-guard-hook.test.sh`. | 1 | `RS-PREFIX`, `RS-NET`, `RS-SHELL`, `RS-REASSIGN`, `RS-WRITE`, `RS-CD`, `RS-PARSE` (deny); an unparseable envelope asks (ADR-157) |

### PreToolUse rewriters (no deny semantics)

Emit `updatedInput` and let the call proceed — see §The third disposition above.
ADR-162 permits exactly one entry in this table.

| Hook | Rewrites | Rule IDs emitted |
|---|---|---|
| `grep-rewrite.sh` | Prepends a `grep()` redefinition to Bash commands carrying a `grep` substring, neutralizing the ugrep shim that reached 9.5 GB RSS against a 21 kB file (#7163). The command itself is left byte-identical. Kill-switch: `SOLEUR_DISABLE_GREP_REWRITE=1`. Observe-only: `SOLEUR_GREP_REWRITE_OBSERVE=1`. Issue #7165. | `grep-rewrite-would-rewrite` (observe-only soak), `grep-rewrite-disarm` (`warn`, envelope could not be built) |

### PostToolUse hooks (no deny semantics)

PostToolUse runs after the tool's write, so these cannot block. Most are telemetry-only; `pencil-collapse-guard.sh` additionally performs a file restore and injects `additionalContext` into the model.

<!-- markdownlint-disable MD038 -->
<!-- #7927: MD038 on this table is cosmetic. Verified with the repo's own markdown-it:
     every span here renders with no edge space (CommonMark strips a single leading and
     trailing space), except one where the leading space is the point -- the cell
     documents a string that is APPENDED, so its space is content. A disable-line comment
     cannot be used: GFM discards anything past a row's closing pipe. -->
| Hook | Sink | Purpose |
|---|---|---|
| `skill-invocation-logger.sh` | `.claude/.skill-invocations.jsonl` | Records every Skill tool call (session_id + skill name) for the monthly skill-freshness aggregator. |
| `agent-token-tee.sh` | `.claude/.session-tokens.jsonl` | Records every Task/Agent invocation envelope (session_id + subagent_type + total_tokens + duration) for compound Phase 1.6 token-efficiency analysis. Kill-switch: `SOLEUR_DISABLE_AGENT_TOKEN_TEE=1`. Issue #3494. |
| `memory-backstop.sh` | `.claude/.memory-backstop.jsonl` | **SessionStart** (`startup|resume|clear|compact`). Adopts the agent process tree into a memory-capped systemd transient scope `soleur-agent-<pid>.scope` under a shared `soleur-agents.slice` (ADR-162, #7166). Records the scope, the terminal scope it is bound to, the caps written, the caps the slice already had (`slice_*_before`, so a mixed-version fleet flapping the shared slice is visible), and `outcome`/`reason`. Never records the session id. Kill-switch: `SOLEUR_DISABLE_MEMORY_BACKSTOP=1` — **if you set it you are unprotected and nothing will tell you.** |
| `pencil-collapse-guard.sh` | `.claude/.rule-incidents.jsonl` (`cq-pencil-collapse-auto-recover`, `warn`) | PostToolUse on `mcp__pencil__open_document`: auto-restores a tracked `.pen` collapsed to empty document state from `git HEAD` + emits an `additionalContext` warning. Fail-open, non-destructive. Issue #4859. |
<!-- markdownlint-enable MD038 -->

## Adding a hook test suite

- **Guard every tool the suite needs** with the canonical line, never a skip:
  `command -v jq >/dev/null 2>&1 || { echo "UNRESOLVED: jq missing — this suite asserted nothing; install jq"; exit 3; }`.
  The taxonomy (whole suite 3, repo-owned file missing 1, one arm non-zero) and what the checker can and cannot
  see live in the header of `hook-suite-dep-unresolved.test.sh`, which runs every guarded suite with the tool removed.
- **Three registrations only whole-repo gates see.**
  - Source `lib/test-incident-sandbox.sh` (`incident-sandbox-coverage.test.sh`).
  - Add an edge or an ALWAYS_ON entry in `scripts/lib/test-affected-paths.sh`, or `lint-orphan-test-suites.sh`
    reports the suite UNCLASSIFIED.
  - If the suite carries an anti-vacuity floor, add a `PROMOTED_FILES` entry in `scripts/guard-vacuity-floor.test.sh`.
    That ratchet reads tracked files, so measure it only after `git add` (#8616).

## Property tests

Generated-input (property-style) suites for hook/lib contracts use `scripts/lib/property-harness.sh` — a seeded `RANDOM` loop with `PROP_SEED` replay + `PROP_RUNS` budget — documented in `scripts/lib/property-harness.md`. Reference suite: `scripts/lib/legal-normalise-property.test.sh`. Property suites for hooks live in `.claude/hooks/` (this directory's glob), for repo libs in `scripts/lib/`; either way the `SUITE_GLOBS` registration plus the placement + edge rules from "Adding a hook test suite" apply unchanged.

## macOS note

`flock` is not installed by default on macOS. Dev machines need:

```bash
brew install flock
```

Without `flock`, the `emit_incident` helper still exits cleanly (the `|| true`
guard) — you just won't get telemetry locally. CI (Ubuntu) always has `flock`.

## Rule-corpus loader (#3493 index/body split, ADR-151 unconditional corpus)

`session-rules-loader.sh` is a **SessionStart** hook (matchers
`startup|resume|clear|compact`) — it does not block tool calls. It injects the
whole rule corpus (`AGENTS.rules.md`, frontmatter-stripped) into
`hookSpecificOutput.additionalContext`, together with the `(N of M rules)` stamp,
the `[session-context]` snapshot, and the tmpfs-guard alarm block.

ADR-151 retired the change-class CLASSIFIER. There is no longer a per-session
class, no conditional sidecar selection, and no fail-closed escape-hatch env var
— every rule is in context from the first turn of every session. The measured
saving from conditionality was ~8% of session-start bytes against a majority
class (70% of sessions were multi-class and loaded everything anyway), and it
cost two silent-drop incidents where a rule was absent from exactly the sessions
it was written to fire on.

### Operator commands

Inspect what the loader recorded for the active session:

```bash
cat .claude/.session-manifests/$(ls -t .claude/.session-manifests/ | head -1)
```

Re-run the loader against a specific worktree:

```bash
bash .claude/hooks/session-rules-loader.sh < <(printf '{"cwd":"%s"}' "$PWD")
```

### Failure modes

- Corpus missing or symlink-rejected → `CONTEXT` is empty, the stamp reads
  `0 of N rules — fail-safe: <cause>`, and the numerator is the
  governance-blackout signal. The denominator comes from the `AGENTS.md` pointer
  count (a FIXED expected set), never from what actually loaded — otherwise it
  would degrade in lockstep and render a truncated corpus as 100%.
- Frontmatter over-strip → the RAW corpus is injected instead (rules preserved,
  frontmatter leaked) plus a loud `WARN` in the stamp.

### Manifests

Per-session manifests at `.claude/.session-manifests/<session_id>.json` carry
the three fields `{timestamp, change_class, rule_ids_loaded}` — sufficient for
SOC 2 CC6.1/CC7.2 evidence ("which rules were in context at session X").
Since ADR-151 the key is kept rather than dropped so the evidence schema stays
stable, and it carries `"all"` on the happy path. On a fail-safe path it carries
`"fail-safe:<cause>"` instead — a bare constant would be unfalsifiable, and a
blackout session would otherwise record `{"change_class":"all",
"rule_ids_loaded":[]}`, asserting "all" for a session that loaded zero rules.

**No manifest is written on the `emit_core_only_fallback` path**, and that is
deliberate rather than an oversight: the dominant reason that path fires is
`cwd` resolving OUTSIDE a git worktree, so writing there would let a crafted
envelope (`{"cwd":"/tmp/x"}`) plant files at an arbitrary location — the exact
vector the `is-inside-work-tree` guard exists to block. The evidence gap on that
path is accepted in exchange for the write guard; the FALLBACK stamp still
carries a `loaded: N of M` count.
The directory is gitignored.

### Bare-root HEAD self-heal

In this repo's layout the root has `core.bare=true` and every feature branch lives in a linked
worktree. After a PR merges and its branch is deleted, the root's `.git/HEAD` can be left as
`ref: refs/heads/<deleted-branch>`. git does not call that an error, but `git rev-parse HEAD` fails
there, the `[session-context] branch:` line reads `HEAD`, and `worktree-manager.sh sync-bare-files`
(`git read-tree HEAD`) cannot refresh the root's on-disk copies.

`session-rules-loader.sh` repairs it by calling `bare-head-self-heal.sh` as a time-boxed child
process (5 s, where `timeout` exists; stock macOS has none and runs it untimed) just before it reads the branch, so the branch line already reflects the repaired
HEAD. The helper header lists the exact conditions. In short: `<dir>/.git` is a real directory whose
config FILE says `core.bare=true` (read from the file, not from `--is-bare-repository`, which
ADR-173 records as lying under a masked config), HEAD names a branch that does not EXIST, and
`refs/heads/main` exists. The write runs with hooks and fsmonitor disabled. It costs no model
tokens and always exits 0.

- **Marker:** exactly one line, `SOLEUR_BARE_HEAD_HEALED from=<old-ref> to=refs/heads/main`,
  appended as the LAST line of `additionalContext` (after the tmpfs alarm block, so lines 1-5 keep
  their positions). A healthy session emits nothing, so absence is the healthy state. It is
  informational: find it by grepping session transcripts for `SOLEUR_BARE_HEAD_HEALED`. No monitor
  or telemetry allowlist consumes it.
- **Never touched:** a HEAD that resolves (including a non-main branch), a ref that exists but
  names a missing object (that is corruption, left for a human), a non-branch ref, a non-bare repo,
  a linked worktree, a `.git` file that redirects elsewhere, a true-bare repo (a mirror or server
  repo is not this layout), a detached HEAD, a repo with no `refs/heads/main`. A failed write
  (`HEAD.lock` held, read-only filesystem) prints no marker, because a marker claims a repair that
  happened.
- **Unborn branches:** HEAD naming a branch that does not exist yet (for example `master`, about to
  be pushed) is repointed to `main` when `main` exists. In this layout the root already holds
  commits, and the marker discloses it.
- **Scope of the trigger:** the heal runs when the session's cwd IS the bare root. A session
  started inside a linked worktree never reaches the root's HEAD, so nothing is repaired until a
  session starts at the root. The same loader is bound for Devin (`devin-dispositions.tsv`), so it
  heals there too. Codex's `.codex/config.toml` and Devin's Git fallback first resolve the active
  worktree, then use the absolute Git directory only after Git reports a bare repository,
  stripping a terminal `/.git` for this layout. Failed discovery stops before hook dispatch.
  Devin retains `CLAUDE_PROJECT_DIR` then `DEVIN_PROJECT_DIR` precedence; Claude uses its
  project-directory variable, and Grok's configuration documents Claude-settings compatibility.
  `plugins/soleur/test/repo-hook-launchers.test.ts` executes these registered command strings
  across synthetic checkout and bare layouts, including paths with spaces, and checks invocation
  semantics. These are command-level tests; they do not certify native lifecycle behavior in
  every harness. Cursor's current slice has no hook execution support.
- **Fail-open:** the loader takes only the helper's first line and only if it starts with the
  marker prefix, so a missing, failing, noisy or hung helper cannot inject anything or fail the
  hook.
- **Bootstrap order:** the bare root's copies of these files are a synced mirror, and the sync
  itself needs a resolving HEAD. The first sync after this landed carries the loader and helper
  to the root; if the root HEAD is already dangling at that moment, heal it once by hand
  (`git symbolic-ref HEAD refs/heads/main`). From then on drift repairs itself.
- **Side effect worth knowing:** with HEAD resolving again, `sync-bare-files` runs its forced
  mirror and prune, which a dangling HEAD had been blocking. That is the point, and it also means
  local drift in the root's legacy working tree is overwritten on the next sync.
- **Follow-up trigger:** if the marker shows up repeatedly, something at the bare root keeps
  moving `HEAD` (a root-level `git checkout`, `git branch -m`, or `gh pr merge --delete-branch`).
  Only then is a guardrail blocking `git symbolic-ref HEAD` / `git branch -m` at the bare root
  worth filing. It is deliberately not built now.

### Bare-root CWD marker

A session anchored at the bare repo root is a valid maintenance context (`cleanup-merged`,
`sync-bare-files`, the `.mcp.json` restore all legitimately run there) but the wrong place for
file-touching work — `go.md`'s Step 1 guard only reaches sessions routed through `/soleur:go`,
so every other misanchored session had no signal at all (#10383).

`session-rules-loader.sh` calls `bare-root-cwd-guard.sh` as a time-boxed child process (5 s
where `timeout` exists; `SOLEUR_BARE_CWD_TIMEOUT_S` for tests), after the corpus read. The
helper applies the same three-term config-FILE predicate as `bare-head-self-heal.sh` —
`<dir>/.git` real non-symlink dir, `core.bare=true` read from the config FILE (never
`--is-bare-repository`, ADR-173), `--absolute-git-dir` identity — so a plain clone, a linked
worktree, a true-bare repo, a masked config, and a symlinked `.git` all stay silent.

- **Marker:** one line `SOLEUR_BARE_ROOT_CWD source=session-start` plus a bounded
  `[bare-root-cwd]` block, appended LAST in `additionalContext` (after the heal marker). The
  block redirects file-touching work to `worktree-manager.sh --yes create <name>`, names the
  legitimate bare-root maintenance commands, and warns that a `.env` at the root is not
  project configuration. It is advisory — SessionStart can only emit context; the hard
  PreToolUse deny is #3206's scope. `git-repo-readiness-diag.sh` emits the sibling
  `source=readiness-diag` variant under the same predicate, and `SOLEUR_BARE_ROOT_CWD` is
  registered in MARKER_RE (`apps/web-platform/server/git-lock-marker-telemetry.ts`) as
  MIRRORED-NOT-PAGED.
- **Fail-open:** the loader accepts only the documented shape (marker first line +
  `[bare-root-cwd]` lines, control chars stripped, capped at 12 lines); a missing, failing,
  noisy or hung helper cannot inject anything or fail the hook.
- **Scope:** fires only when the session's cwd IS the bare root — a bare-root subdirectory
  does not match the gitdir-identity term (tracked as a #10392 candidate). Legitimate
  maintenance sessions see the block on every start; that is the disclosure, not a refusal.
- **Plugin-level arm (#10392):** `plugins/soleur/hooks/bare-root-cwd-guard.sh` carries the
  same three-term predicate in the plugin payload, registered in `hooks.json` with a `""`
  SessionStart matcher so OTHER repos on the machine get the arm. It dedups against repos
  already carrying `session-rules-loader.sh` (marker grep + registry reference), emits
  `SOLEUR_BARE_ROOT_CWD source=plugin-session-start`, and uses topology-generic
  `git worktree add` redirect text — a genuinely bare customer repo (truebare) stays silent.
- **Shared context sanitizer (#10395):** `.claude/hooks/lib/context-sanitize.sh` (byte-equal
  copy at `plugins/soleur/scripts/lib/context-sanitize.sh`) is the single strip helper all
  context/display boundaries call — three variants (strip-all / keep-`\t\n` / keep-`\n`-only)
  that additionally remove DEL and the UTF-8 line-break class (NEL, U+2028, U+2029). Each
  adopt site keeps a `declare -F` fallback carrying its pre-change strip set so an
  unreadable lib degrades to status quo. `context-sanitize.test.sh` pins the byte contract,
  the `cmp` parity, and the drift-sentinel enumeration.

### Sharp Edges (SessionStart hook design)

- **`set -e` between classifier and emit is a `single-user incident` vector.**
  Any SessionStart hook that emits `hookSpecificOutput.additionalContext`
  MUST guarantee non-empty output on every error path. A non-zero exit from
  `mkdir -p`, `jq`, `git`, or a disk-full manifest write makes Claude Code
  inject zero additional context — the agent boots with only the pointer
  index and NO rule bodies, including compliance-tier rules.
  `session-rules-loader.sh` uses `set -uo pipefail` + `trap ERR
  emit_core_only_fallback` to keep the agent in a safe-degraded state
  instead of a no-rules state.
- **Envelope `cwd` is untrusted.** Assert
  `git rev-parse --is-inside-work-tree` against the resolved `REPO_ROOT`
  before writing files relative to it; otherwise a crafted envelope
  redirects manifest writes to any operator-writable directory.
- **Envelope `session_id` is untrusted as a filename component.** Sanitize
  to `[A-Za-z0-9._-]` and reject `.`/`..`/empty. Substring matching against
  the parent directory is insufficient.
- **Symlinked sidecars are an injection vector.** Reject `[[ -L ]]` reads
  before concatenating into `additionalContext`.

## F2 prod-write defer gate (`prod-write-defer-gate.sh`)

A PreToolUse(Bash) hook that defers a hardcoded list of prod-write commands
for explicit operator approval. Position 4 in the PreToolUse(Bash) chain,
after `ship-unpushed-commits-gate.sh`. Also registered for the `Monitor` tool
(#8486): a Monitor script is a shell command in the same `tool_input.command`
slot, so a write started as a monitor does not bypass the gate.

### Manifest (4 entries; the first three telemetry-driven)

| `rule_id` | matches |
|---|---|
| `prod-write-defer-git-push-main` | `git push origin {main,master,HEAD:main,HEAD:master}` incl. `-f`, `--force-with-lease`, refspec, env-prefix, wrapped via `-- <cmd>`, chained `&&`/`;` |
| `prod-write-defer-terraform-apply` | `terraform apply` and `tofu apply`, incl. options before `apply` (`terraform -chdir=infra apply`; CTO ruling D7) (same anchors) |
| `prod-write-defer-operator-ack-script` | a write-mode invocation of any operator script that gates its production writes on the operator-script library's TTY ack (#8486, ADR-249): `flag-create`/`flag-delete` (dir-qualified, or bare after `cd` into the skill dir), `flip.sh`, `set-role.sh`, `provision-hetzner.sh`, `audit-sentry-extra-text-references.sh --apply`. Direct execution, interpreter words, `doppler run --`, `bash -c`, and PTY wrappers (`script`, `unbuffer`, `expect`, `pty.spawn`, `yes \|`) all match. Every call in the command is evaluated; `--dry-run` escapes only within that call's own argument tail, never under a PTY wrapper; a reader (`cat`, `grep`, `git`, …) escapes unless the command pipes into a shell. Fails CLOSED on its own error. Population pinned to `plugins/soleur/test/fixtures/operator-ack-arms.tsv` by set identity (Guard 3 in the `.test.sh`). |
| `prod-write-defer-doppler-secrets-stdout` | `doppler secrets {set,delete,upload} ... --config {prd,prd_terraform,prd_orchestration,dev,ci}`, the equals form `--config=prd`, and a `DOPPLER_CONFIG=prd` prefix with no flag (the last three added by CTO ruling D7; rejects `prd-staging`, `--help`/`-h`); widened 2026-05-18 via #4029 — `delete` renders the post-deletion surviving-secrets table to stdout, leaking value chunks from sibling secrets; `prd_orchestration` added at PR review since tenant-* runbooks operate against it |

**Expansion gate.** New entries normally land only after 2-week dry-run
telemetry. `prod-write-defer-operator-ack-script` is the exception: after #8486
no legitimate agent invocation of those scripts exists in write mode (the
script itself refuses a write with no TTY, exit 64, before any credential
fetch), so a false-positive defer costs nothing a correct run would have
produced. The existing three rules still evaluate their read-only escape
against the whole command; that pre-existing escape is tracked in #8662.

Regex engine: bash ERE with POSIX `[[:space:]]`. Anchor
`(^|&&|\|\||;|[[:space:]]--[[:space:]])` catches wrapped invocations per
`knowledge-base/project/learnings/2026-05-12-cross-session-lock-lease-bash-primitives.md`.

### Modes

A matched call whose envelope carries a non-empty (or non-string, or unreadable) `agent_id` is a subagent and is DENIED with `kind: "deny_subagent"` (dry-run: `would_deny_subagent`, allow) before the bypass and modes below apply, because a subagent cannot approve a defer and a defer silently ends its run (ja-wf-02, ADR-249 §Decision item 5): a liveness fix, not containment. The deny covers only commands the matcher above recognises (canonical spellings after `^`, `&&`, `||`, `;`, `(` or ` -- `); spellings after a single pipe or a newline, `bash -c`, other wrappers, absolute paths and unlisted doppler shapes are not matched (#13907), and a single- or double-dash `help`/`h` word anywhere in the command (terraform also `version`/`v`) escapes the terraform and doppler rules, the only two entries in `READONLY_FLAG_PATTERNS`; the git-push-to-main rule has no such escape (#8662).

- **`SOLEUR_DEFER_DRYRUN=1`** (dry-run; introduced in PR #3787, demoted from default to opt-in in PR #3800). Match → emit
  `kind: "would_defer"`, return `{}` (allow). Collects telemetry without
  blocking work.
- **`SOLEUR_DEFER_DRYRUN=0`** (DEFAULT, hardcoded fallback; enforce-flipped in
  PR #3800 after an 18-day dry-run review). Match → emit `kind: "defer_requested"`,
  append `.claude/logs/approvals.jsonl` row, return the wrapped defer
  envelope:

  ```json
  {"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"defer","permissionDecisionReason":"..."}}
  ```

  CC pauses the session silently; the resume hint
  (`claude --resume <session_id>`) is emitted to stderr so the operator can
  see it. See `DEFER-DECISION-PAYLOAD-SHAPE.md` for the empirical decision
  on `"defer"` and the load-bearing `hookEventName` field requirement.

### Bypass policy

`CLAUDE_HOOK_BYPASS=1` allows the call **only when**
`CLAUDE_HOOK_BYPASS_REASON` is also set (authorial requirement; no
interactive TTY-prompt path). Missing reason → `kind: "hook_self_fault"`
and DENY (fail-CLOSED). Operator identity is resolved
`CLAUDE_HOOK_BYPASS_OPERATOR` → `SOLEUR_OPERATOR_EMAIL` → `GITHUB_ACTOR` →
`git config --global --get user.email` → `unknown@local`. Bypass entries
go to `.claude/.rule-incidents.jsonl` as `kind: "bypass"`, NOT to the
approvals log — approvals.jsonl only records `tty_resume`/`env_override`/
`ci_actor` per the approval-method enum.

### Approval log (`.claude/logs/approvals.jsonl`)

Append-only, flock-guarded, 1-year TTL via `LOG_ROTATION_AGE_SECONDS`.
Schema:

```json
{"timestamp":"...","tool":"Bash","args_hash":"<sha256>","resolved_command":"...","operator_email":"...","approval_method":"tty_resume|env_override|ci_actor","rule_id":"...","session_id":"..."}
```

GDPR boundary: operator email = operator's own data; operator is both
controller and data subject. No third-party data subject content flows.
**External-observability boundary:** piping `approvals.jsonl` (or any
`.claude/logs/*`) to Sentry, Datadog, Plausible, or any external service
requires a DPA review — out of scope for this PR.

**Secret-in-argv caveat:** `doppler secrets set FOO=<value> --config prd_terraform`
captures the secret VALUE verbatim in `resolved_command` (capped 1024B,
unredacted) and in `.claude/.rule-incidents.jsonl` `command_snippet`. The
gate exists to surface the call for explicit approval, NOT to scrub it —
the originally-planned F1 redaction sibling was deferred to roadmap (see
PERMISSION-DENIED-PAYLOAD-SHAPE.md). The widened rule (2026-05-18 / #4029)
also covers `doppler secrets delete X --config prd` — `delete` does not
take a value argv slot, but the post-deletion stdout render is the leak
surface; the gate still fires so the operator can opt into `--silent` +
`>/dev/null 2>&1` before approving. Until F1 lands, treat `doppler
secrets set FOO=<value>` as a sensitive command surface; do not paste
`approvals.jsonl` / `.rule-incidents.jsonl` contents into bug reports or
external services. The `.gitignore` exclusion prevents accidental commit;
this caveat covers the share-into-tracker surface.

### Audit-trail review cadence (2-week dry-run window)

Run weekly during the dry-run window:

```bash
jq -c 'select(.kind == "would_defer") | .rule_id' \
  .claude/.rule-incidents.jsonl \
  | sort | uniq -c | sort -rn
```

Top-rule-id offenders inform manifest refinement. Add a new TARGETS entry
only after observer-side telemetry shows the pattern in actual workflow —
the dry-run window does NOT include CI/scheduled-runs (their
`.rule-incidents.jsonl` is ephemeral). Candidates parked for telemetry-
gated addition: `wrangler secret put` (prod), `supabase --linked db push`,
`stripe ... --live`, `gh release create`, `gh pr merge --admin`.

The enforce-flip (`SOLEUR_DEFER_DRYRUN` default 1 → 0) shipped in PR #3800
after the 18-day dry-run review confirmed manifest hit-rate (real prod-write
demand on the terraform-apply and doppler-secrets rules; zero phantom-rule
noise). Enforce is now the hardcoded default; set `SOLEUR_DEFER_DRYRUN=1` to
opt back into dry-run telemetry mode.

### Operator stage approval hook (`plugins/soleur/hooks/operator-stage-approval.sh`, ADR-264)

A sibling of this gate that ships in the plugin (`plugins/soleur/hooks/hooks.json`),
not in this directory, so it reaches a founder's install. It gates the write of a
staged (v2) generated operator script, `bash <script> --stage <name> --apply
--plan-digest <d>`, which an agent runs with no terminal. It recognises the script
by its `SOLEUR-GENERATED-OPERATOR-SCRIPT v2` header line, mints a one-time receipt
bound to that exact command, rewrites the command to carry the receipt's nonce and
answers `ask`, so the harness approval prompt on the exact command is the human
acknowledgement. Headless runs `defer`; `bypassPermissions`, `dontAsk` and auto
modes `deny`. A command that matches both this gate's rule 4 and that hook resolves
by the precedence deny > defer > ask > allow. Rule 4 is unchanged and still covers the
legacy typed-yes scripts. The approval guards against an agent acting on a mistaken
instruction, not against a compromised one. Decision record:
[ADR-264](../../knowledge-base/engineering/architecture/decisions/ADR-264-generated-operator-scripts-are-agent-run-in-stages.md).

### F1 PermissionDenied event hook (deferred)

A complementary kernel-decided-denial telemetry hook was planned but
**collapsed to a roadmap entry** at Phase 0.1 empirical probe: CC 2.1.142
does NOT fire a `PermissionDenied` hook event. See
`PERMISSION-DENIED-PAYLOAD-SHAPE.md` for the probe details. F1↔F2 were
designed to capture **disjoint** event sets — F1 for kernel-decided
denials, F2 for hook-decided defers; with F1 deferred, F2 is the
load-bearing piece.

## Soak-gated follow-through enrollment gate (`ship-soak-followthrough-gate.sh`)

A PreToolUse(Bash) hook that blocks `gh pr ready` / `gh pr merge --auto` when
the PR (or its linked plan/spec) declares a **post-deploy soak / time-gated
close criterion** for a tracker issue that is NOT enrolled in the follow-through
sweeper. Mechanical twin of `ship/SKILL.md` §"Soak-Gated Follow-Through
Enrollment Gate" (`wg-pm-class-followthrough-for-operator-dogfood`) and a sibling
of `ship-operator-step-gate.sh`. Wired in the PreToolUse(Bash) chain after
`ship-operator-step-gate.sh`.

- **Fail-open:** non-merge command, no PR, no soak signal in the corpus, a tracker
  that can't be resolved (gh error), an HTML-comment override
  `<!-- gate-override: soak-followthrough-enrollment -->`, or
  `SOLEUR_SKIP_SOAK_FOLLOWTHROUGH_GATE=1`. An override whose paragraph (or, when
  the marker stands alone, the next paragraph) matches `SESSION_EXECUTOR_RE` is
  void (PR #12865). A human-gated decision is an exit-5 probe, not an override.
- **Fail-closed (deny):** a soak signal is present AND ≥1 referenced **OPEN**
  tracker is definitively unenrolled (missing the `follow-through` label, the
  `<!-- soleur:followthrough … -->` directive, or its on-disk
  `scripts/followthroughs/*.sh`). Closed trackers are exempt. Also: the override is
  void and no referenced tracker is OPEN and enrolled; a tracker `gh` cannot read
  proves nothing there. Deleting the void override clears this (accepted residual).
- `SOAK_RE` is kept **byte-identical** to the SKILL gate's regex; the parity is
  asserted by `plugins/soleur/test/ship-soak-followthrough-enrollment-gate.test.ts`.
- **Why:** 2026-06-29 — PR #5671 (#5673) and PR #5675 (#5689) both shipped
  soak-gated closures in prose with no sweeper enrollment; both trackers were
  left to rot until caught manually. See
  `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`.

## Merge-boundary auto-close guard (`pre-merge-auto-close-scan.sh`)

A PreToolUse(Bash) hook on `gh pr merge`. GitHub's issue-closing parser reads the
**PR title, the PR body and the squash commit body**, so a closing keyword in any
of the three auto-closes on merge. Two checks, evaluated in this order:

**Body file, subject and commit bodies.** A `--body-file <path>` is scanned
**in addition to** the PR's commit bodies, never instead of them. Every pflag
spelling counts: `--body-file p`, `--body-file=p`, `-F p`, `-Fp`, `-F=p`, and a
boolean bundle ending in `F` (`-sF p`, `-dsFp`). The path may be quoted or
backslash-escaped (`--body-file "/p/sp ace/b.md"`, `-F '/p/b.md'`): the value is
read from the quote-token copy of the merge segment, in which each quoted span is
one opaque token, so quoted text inside a commit message still cannot forge a
merge or an override. A relative path is always scanned at the payload cwd (where
gh runs unless the command moves it), not the hook's own cwd, when that file
exists. The hook does not model the shell's directory: when any command text
precedes the merge's `gh` (a `cd`, a subshell, `env -C`, a launcher, an
assignment), it also announces that gh may run elsewhere and asks for an absolute
path. Scanning a file gh may not send can only add a block; the file gh does send
from another directory is not read (the stated residual). Only the `gh pr merge` segment counts: in
`git commit -F x && gh pr merge`, `x` is a commit message file. The
`--subject`/`-t` value (the squash commit subject) is scanned as a further
surface. The repo's squash message setting is `COMMIT_MESSAGES` and merges go
through a `SQUASH` merge queue, so the branch commit messages can still reach
`main` whatever the body file says (#13373). The commits are read from
`gh pr view --json commits`, not local `HEAD`; a failed read or an empty list
denies with `reason=commit_bodies_unreadable`, and a list of 100 or more (gh's
page cap, so possibly truncated) denies with `reason=commit_list_truncated`. A
contaminated body file is denied exactly as a contaminated commit body is. It
must be `--body-file`, not inline `--body`: an inline override, a body file
named `-` (stdin), and a path the hook cannot read (one carrying an unexpanded
`$VAR`) are announced and the commit bodies are scanned regardless. The PR
scanned is the first positional argument of `gh pr merge` wherever it sits
(`gh pr merge --squash --auto 5`); one carrying an unexpanded `$VAR` falls back to
the current branch's PR, announced. The command-position anchor
(`lib/gh-merge-anchor.sh`) is shared with `ship-kb-archive-gate.sh`; that hook's
header says which of the two misses which spelling. Added in #7516; widened to
always scan both surfaces in #13373.

**The shared anchor lib (#13387 R5-2, R5-3, R6-3 to R6-8, R7-6 to R7-9, R8-2 to R8-4).**
`lib/gh-merge-anchor.sh` carries the anchor fragments, the whole anchor
`_MERGE_RE`, its one terminator `_MERGE_END` (`merge` then a space, `;`, `&`,
`|`, `)`, a redirection `<` or `>`, or the line end, so `gh pr merge; echo ok`,
`(gh pr merge)` and `gh pr merge>log` are merges and `gh pr merge-x` is not),
the test `gh_merge_has`, the counter `gh_merge_count`, the continuation join
`gh_merge_join`, `gh_merge_subst_copy` and `gh_merge_anchor_ready`, for these
two hooks only (`ship-unpushed-commits-gate.sh`, `pre-merge-rebase.sh` and
`guardrails.sh` keep their own anchor for now; #13456 moves them). Both hooks'
gates and counts go through `gh_merge_has` and `gh_merge_count`; the archive
gate's census readers append a named argument tail to `_MERGE_RE`; the tails
are not terminators, so those readers rely on `gh_merge_has` having matched
first. `gh_merge_join` deletes each line continuation as bash does: a
backslash-newline counts only when that backslash is not itself escaped
(`a\\` then a newline is a literal backslash and a separator) and not in a `#`
comment (a comment ends at its newline). It runs perl only for text holding a
backslash-newline. The scan hook joins its quote-blanked text with it; the
archive gate joins its raw command once, and its plain copy's merge flag and
count, its substitution copy and its census all read that joined text, so a
merge a continuation hides from one reading cannot cancel a hidden one in
another (`echo \` then a newline then `gh pr merge 1` is an echo argument in
both hooks).
`gh_merge_subst_copy` reads each unquoted `$(...)` or `$((...))` as one
placeholder word, so `GH_TOKEN=$(gh auth token) gh pr merge 5`,
`env GH_TOKEN=$(…) gh pr merge 5` and `timeout $((60)) gh pr merge 5` are seen.
It keeps a substitution, `$(...)` or `$((...))`, as is only when its body holds
a `gh … pr merge` in command position (`out=$(gh pr merge 5)`); a body that
merely names `merge` (`$(git merge-base HEAD main)`) is collapsed like any
other. That copy only adds a deny, never clears one: when the plain copy holds
no merge, the copy is judged; when the copy holds more merges than a plain copy
that holds one, a merge sits behind the substitution where neither hook can
check it, so both deny with `reason=hidden_merge`. The archive gate judges the
copy in the same process (one census per call). Each hook builds a copy only
when its continuation-joined text holds `$(` (bash deletes a backslash-newline
before it reads `$(`, so `GH_TOKEN=$\<newline>(gh auth token)` counts): the scan
hook tests its two plain copies, the archive gate its joined command. When the
lib is missing or was sourced before
`lib/incidents.sh`, each hook stands down through `hook_stand_down` (in
`lib/incidents.sh`, so it exists when the anchor lib does not), and only for a
command that names `merge`: exit 0, a `[<hook>]`-prefixed `systemMessage`
naming the remedy (restore the lib from main or fix the source order; do not
merge until the hook runs) and a `degraded` incident row with no command text,
not a stderr line nobody sees. When `hook_stand_down` is unavailable, each hook
prints a fixed `systemMessage` saying so: the scan hook, which sources
`lib/incidents.sh` optionally, says `lib/incidents.sh missing or lacks
hook_stand_down`; the archive gate, which sources it fail-hard, says
`lib/incidents.sh lacks hook_stand_down (out of date)`. The `merge` check for
that stand-down reads different text in each hook: the scan hook tests its
quote-blanked command (`$SCAN_J`, so a quoted commit message that names merge
does not count), the archive gate its raw command. Both hooks also stand down
this way before the payload is parsed: the scan hook when jq or
`lib/hook-input.sh` is missing, the archive gate when `lib/hook-input.sh` lacks
`hook_parse_input`. There the `merge` check reads only the payload's command
(`hook_payload_command` in `lib/incidents.sh`: jq where it runs, the
`"command":"…"` field's text otherwise), never `cwd`, the transcript path or
the description, so a worktree path that names merge does not fire it. Only the
first merge of a command is scanned here; a command holding more says so in a
`systemMessage`.

**Negation is not parsed.** GitHub's parser is negation-blind: a commit line that
pairs a negated close-keyword with `#N` still closes `#N` (the #7516 case). This
hook and the canonical scanner do not parse negation either; they flag the line.
Because the commit messages land on `main`, clearing one takes a message-only
history rewrite plus `git push --force-with-lease`, and both deny texts say so.

1. **follow-through label gate** — denies a close of any form (standalone or
   prose-embedded) when the target issue is **OPEN** and carries
   `follow-through`. Closing such a tracker makes the daily sweeper skip it — it
   evaluates only OPEN issues — so the soak verification it exists to enforce
   silently never runs. A closed tracker is exempt: the harm is already done and
   denying would be a pure false positive.
2. **prose-embedded arm** — denies a close-keyword appearing after prose on its
   line, for any issue. A standalone `Closes #N` stays allowed; that is the form
   every ordinary fix-PR uses.

The deny names the issue **and every surface it was found in**, because the
keyword often has to be scrubbed in more than one.

### The five follow-through / auto-close surfaces

The hook header points here for the authoritative map. In lifecycle order:

| Surface | Trigger | Role |
|---|---|---|
| `follow-through-directive-gate.sh` | `gh issue create --label follow-through` | denies **creating** a tracker without a valid sweeper directive |
| `/ship` Phase 6 | pre-`gh pr create` | blocks any auto-close match whose issue is outside the PR's intended set — **broader** than this hook's prose arm (it flags standalone closes too) |
| `pr-quality-guards.yml` (`auto-close-scan` job, folded #8902) | `pull_request` events | **observational only** (always exits 0; its header says so) |
| `ship-soak-followthrough-gate.sh` | `gh pr ready` / `merge --auto` | denies when a referenced tracker is **missing** sweeper enrollment, or an override names a session-held executor and no tracker is enrolled |
| **this hook** | plain `gh pr merge` | denies when a referenced issue **has** the `follow-through` label |

The last two read the same label with **inverse** intent and can both fire on
one `--auto` merge, so each deny names itself and its own override. No single
surface is authoritative for every bypass — `/ship` Phase 6 is the earliest and
broadest for the agent-driven path, but only an `on: issues.closed` reversal
layer covers the merges no PreToolUse hook sees (web UI, admin, CI-queued).

- **Fail-open** for the decision, **reported** for diagnosis. A failed
  `gh pr view`, an unresolvable scanner, a failed label lookup, or issues beyond
  the fan-out bound each emit a `systemMessage` (the operator-visible channel on
  an exit-0 hook — plain stderr is discarded there) plus a `rule-incidents.jsonl`
  row for the CI aggregator. The no-PR-found case is deliberately silent so
  pre-PR merge attempts do not cry wolf.
- **Best-effort, not a boundary.** Bypassed by merging from `main`, the web UI,
  an admin merge, a CI-queued `--auto` merge (title, body and labels can all
  change in the queue window — and `--auto` is the workflow's *mandated* merge
  form, so this is the common case), and the
  `OWNER/REPO#N` / full-issue-URL reference forms the canonical scanner does not
  recognise. `main` **does** carry server-side rulesets with required status
  checks, so a durable backstop can be added there; none covers this class today.
  `follow-through-closure-guard.yml` (`on: issues.closed`) is *structurally* the
  right reversal layer but is currently scoped by its `if:` to the callback-URL
  class, so it does **not** yet back up this gate — widening it is tracked in
  #6791.
- **Why:** #6775 — the PR-body arm was dead code for 17 days. The hook built its
  own repo slug with a `sed` that leaves `.git` on SSH remotes, `gh` errored, and
  `|| true` swallowed it. Its test's `gh` stub ignored `argv`, so the body-path
  case passed against a path that never ran. `stub-argv-fidelity.test.sh` now
  makes that stub class un-shippable.

## Escape-hatch inventory

Every **denial override** for the merge/ship gates in this directory. Each
disarms exactly one check — none is a global bypass, and reaching for a broad one
to silence a narrow false positive is how a guard goes quietly dark.

| Env | Hook | Disarms |
|---|---|---|
| `SOLEUR_ACK_AUTOCLOSE=1` | `pre-merge-auto-close-scan.sh` | **Both** checks — it is read above corpus construction. Use only when the broad prose deny is a genuine false positive. |
| `SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1` | `pre-merge-auto-close-scan.sh` | The `follow-through` label gate only; the prose-embedded arm stays armed. The correct hatch when a PR genuinely resolves a tracker. |
| `SOLEUR_SKIP_SOAK_FOLLOWTHROUGH_GATE=1` | `ship-soak-followthrough-gate.sh` | The soak-enrollment deny on `gh pr ready` / `gh pr merge --auto`. |
| `SOLEUR_SKIP_OPERATOR_STEP_GATE=1` | `ship-operator-step-gate.sh` | The undeferred-operator-step deny. Reserved for the rare attestation case (`wg-block-pr-ready-on-undeferred-operator-steps`). |
| `SOLEUR_SKIP_CMO_CONTENT_GATE=1` | `ship-cmo-content-gate.sh` | The CMO content-opportunity deny on feat PRs (`hr-before-shipping-ship-phase-5-5-runs`). |
| `SOLEUR_SKIP_RUNBOOK_SSH_GATE=1` | `ship-runbook-ssh-gate.sh` | The `hr-no-ssh-fallback-in-runbooks` deny on runbook edits. |
| `CLAUDE_HOOK_BYPASS=1` (+ `_REASON`) | `prod-write-defer-gate.sh` | The prod-write defer. Requires a reason and is audit-logged — see the F2 section above. |
| `SOLEUR_DISABLE_GREP_REWRITE=1` | `grep-rewrite.sh` | The `grep()` prefix rewrite. Not a denial override — it disarms the **rewrite** disposition, restoring the ugrep shim and with it the 9.5 GB blowup (#7163). Listed here because it is the rollback lever for a hook on the hot path of every Bash call, and is read as the hook's first executable statement so it works even when the hook's own dependencies are broken. **Operator-only, and requires a session restart** — a PreToolUse hook is spawned by the `claude` process, so an inline `VAR=1 <cmd>` or an `export` from a Bash call cannot reach it (measured). An agent needing per-call escape uses `command grep`, which bypasses both the shim and this rewrite. |
| `SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1` | `plugins/soleur/hooks/destructive-command-guard.sh` | The whole guard: exits 0 with no output, as the hook's first executable statement (before any dependency probe). Exactly `1` only; empty, `0` and anything else leave it on. **Operator-only, and requires a session restart** — the hook is spawned by the `claude` process, so an inline `VAR=1 <cmd>` or an `export` from a Bash call cannot reach it. Set it in the shell that starts the session, or in a settings-level `env` block (`settings.json` `"env"`), which no Bash guard sees and which an agent that can edit a settings file can also use: this is a seatbelt, not a boundary (ADR-277, D2/D5). Hosted sessions set it through `AGENT_ENV_OVERRIDES`. |
| `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S` | `plugins/soleur/hooks/destructive-command-guard.sh` | **Tests only; never set it in a session.** A test seam, not an override: a value `0`-`5` LOWERS the guard's deadline (never raises it). `0` refuses every Bash call that reaches the parser under `bound-deadline` (a blank or comment-only command has no record and is not refused); `1`-`5` trips only on a host slow enough to reach that many seconds. The reason names the variable. Any other value is ignored. Unset it and restart the session. |
| `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD` | `plugins/soleur/hooks/destructive-command-guard.sh` | **Tests only; never set it in a session.** A test seam, not an override: a value `1`-`9` makes the guard stop reading after that many simple commands as if its clock ran out, so a longer command is refused under `bound-deadline` (or asked after a match; a deny already found in the part read stays that deny), and the reason names the variable. Any other value is ignored. Unset it and restart the session. |
| `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` | `plugins/soleur/hooks/review-seat-guard.sh` | The whole guard: exits 0 with no output as its first statement. Exactly `1` only. Operator-only and requires a session restart, like `SOLEUR_DISABLE_DESTRUCTIVE_GUARD`. Hosted sessions set it through `AGENT_ENV_OVERRIDES` (ADR-339). |

Not denial overrides, documented elsewhere in this file: `SOLEUR_DEFER_DRYRUN`
(F2 mode switch), `SOLEUR_DISABLE_AGENT_TOKEN_TEE`, `SOLEUR_DISABLE_SKILL_LOGGER`,
`SOLEUR_DISABLE_CONTEXT_QUERIES`, `SOLEUR_DISABLE_PHASE_HINT` (telemetry
kill-switches), `SOLEUR_GREP_REWRITE_OBSERVE` (grep-rewrite observe-only soak),
`SOLEUR_DISABLE_MEMORY_BACKSTOP` (memory backstop — see below),
`SOLEUR_DEFER_TARGETS_OVERRIDE` (F2 manifest override).

## Memory backstop (ADR-162, #7166)

`memory-backstop.sh` is a **SessionStart** hook (matchers
`startup|resume|clear|compact`). It asks the operator's own systemd manager to
put this agent session's whole process tree into
`soleur-agent-<pid>.scope`, capped at `MemoryHigh=6 GiB` / `MemoryMax=7 GiB` /
`MemorySwapMax=0`, underneath a shared `soleur-agents.slice` capped at
`16 GiB` / `20 GiB` / swap `0`. It exists because on 2026-08-01 a single runaway
search reached 9.5 GB RSS, exhausted memory and swap, and took down six
concurrent agent sessions at once.

It **never blocks a session**: `exit 0` on every path, and every non-applied run
is logged with a machine-readable `reason` (`disabled`, `no_busctl`, `no_bus`,
`claude_pid_not_found`, `no_terminal_scope`, `cap_out_of_range`,
`concurrent_apply`, `adoption_unverified`). On a machine with no per-user systemd
bus (CI, Docker, macOS) it does nothing at all.

### Resolution order (#9239)

`.claude/settings.json` does **not** exec the hook file directly. It invokes
`bash "$CLAUDE_PROJECT_DIR"/.claude/hooks/memory-backstop-resolve.sh` — a thin
resolver shim, `bash`-prefixed for mode-bit immunity (the #7151 `EACCES`
defect). The shim selects the newest installed copy of `memory-backstop.sh`
from a fixed candidate set, in precedence order:

1. `<checkout>/.claude/hooks/memory-backstop.sh` — the session's own checkout
2. `${XDG_DATA_HOME:-~/.local/share}/soleur/hooks/memory-backstop.sh` — the
   managed path, written by the shim itself (see below)
3. `~/.claude/plugins/cache/*/*/*/hooks/memory-backstop.sh` — the Claude
   plugin cache (glob; every installed version)
4. `~/.local/share/devin/cli/plugins/cache/*/*/hooks/memory-backstop.sh` — the
   Devin plugin cache (glob)

Plugin-cache candidates must additionally sit under a path component
containing `soleur` — a *foreign* plugin shipping a namesake
`hooks/memory-backstop.sh` is ignored no matter what marker it carries
(disabled-but-cached plugin entries can outlive enablement, so the glob alone
is wider than the trust model intends).

Each candidate is ordered by its `BACKSTOP_REVISION=<n>` marker, read with
`grep` — never `source`d, because a candidate's text is unverified code
(ADR-156 posture applied to hook bodies). The pattern is line-anchored
(`^[[:space:]]*(readonly )?BACKSTOP_REVISION=<digits>`) so a `#`-commented
decoy line cannot inflate a candidate's revision. The highest revision wins;
a missing or non-numeric marker counts as revision 0, and **ties resolve to
the checkout copy** so a local uncommitted edit wins over an equally-versioned
installed one. A winner that fails `bash -n` is demoted to the next candidate.

The marker is a **trusted ordering signal, not an authenticity check** — every
candidate is a same-uid-writable file, so marker forgery is already inside the
trust model. It does no more than order copies.

**Managed-path trust.** The managed candidate and the publish destination are
both refused when the `${XDG_DATA_HOME:-$HOME/.local/share}/soleur/` tree is
owned by another uid; a dir we own gets group/other-writability stripped
(idempotent `chmod go-w`, never a grant — a deliberately read-only dir stays
read-only). This is the only path that can escape the same-uid trust model —
`XDG_DATA_HOME` is env-steerable, so a foreign-writable data home could plant
the file every session then execs.

**Self-publish.** When the winner is not the managed copy and its revision is
strictly newer than the managed copy's, the shim atomically installs it to the
managed path (`install -m 0755` to a `tmp` sibling, then `mv`) **before**
exec'ing it — a hook that crashes still leaves the upgrade installed, so one
fresh session upgrades the whole host. Concurrent SessionStarts serialize the
install under `flock` with an in-lock revision re-check. A `bash -n`-broken
managed copy counts as revision 0 for the publish comparison, so corruption in
the managed file starves nothing. `bash
.claude/hooks/memory-backstop-resolve.sh --print-resolution` reports
`resolved=<path> revision=<n> managed=<path> managed_rev=<n>` read-only — no
publish, no exec.

Two publish-side consequences worth knowing:

- **An unmerged experiment self-publishes.** Bumping `BACKSTOP_REVISION` in a
  local checkout or open PR makes that copy win and install host-wide until a
  newer marker ships — the same self-heal channel, pointed at unreviewed code.
  Revert by deleting the managed file (`rm -f
  "${XDG_DATA_HOME:-~/.local/share}/soleur/hooks/memory-backstop.sh"`), which
  returns the next session to the remaining candidates.
- **Rollback is fix-forward only.** A released bad revision self-publishes and
  keeps winning over older copies everywhere. There is no down-revision path:
  recovery means shipping a *higher* revision (revert-with-bump) or setting
  `SOLEUR_DISABLE_MEMORY_BACKSTOP=1` meanwhile.

**Managed-path lifecycle.** `soleur/` under the data home (hook, `lib/`, and
`.publish.lock`) is permanent host state with no uninstall story — deleting
the directory returns resolution to checkout+caches harmlessly, and it is
recreated on the next publish-worthy session.

**Revision-bump contract.** `BACKSTOP_REVISION` is the only ordering signal,
so every behavioral change to `memory-backstop.sh` must bump it — *strictly
increase* it: the resolver compares with `>`, so a same-or-lower marker is
undeliverable. `scripts/check-backstop-revision.sh` enforces the bump as a
required CI failure and also watches `lib/log-rotation.sh` (part of the
executed protection tree; it carries no marker of its own, so a lib edit must
ride a hook bump). The vendored payload copy
(`plugins/soleur/hooks/memory-backstop.sh` — shipped so `claude plugin
update` reaches the plugin-cache candidates) is pinned byte-equal to the repo
hook by `plugins/soleur/test/backstop-parity.test.ts`, which also pins this
wiring (Guard 3).

**Ledger schema 2.** Ledger lines in `.claude/.memory-backstop.jsonl` carry
three fields beyond schema 1: `backstop_revision` (the running copy's marker),
`resolved_from` (the path the resolver selected; empty when the hook was run
directly), and `repaired` (count from `repair_stale_scopes`). The fields are
explicit so "a stale copy ran" is evidence, not inference — schema-1 lines
(missing them) identify a checkout too old to carry the shim.

**Stale-scope repair.** `repair_stale_scopes` runs inside the hook's flock on
every SessionStart: any `soleur-agent-*.scope` unit whose runtime caps differ
from the current constants is converged in place via `busctl
SetUnitProperties ... true` (runtime-only — never persistent config, never
re-derived `BindsTo`). A scope adopted under old caps is repaired by the next
SessionStart on the host, no restart required.

Consequence, stated plainly: **repair clamps deliberate operator raises too.**
A per-session `systemctl --user set-property --runtime soleur-agent-*.scope
MemoryMax=infinity` (the documented remedy below) survives only until the next
SessionStart anywhere on the host re-converges that scope. The hook cannot
today distinguish "stale caps" from "deliberately raised caps" — if you need a
lasting raise, re-run the set-property after any intervening session start.
`OOMPolicy` is *not* in the repair set: systemd 261 rejects it on scopes
(creation-only) and `SetUnitProperties` is all-or-nothing, so including it
would drop the four caps with it — the re-entry refresh applies the same
exclusion (#9246).

### If a session gets stopped

Remedies are listed **narrowest first** — the last one is fleet-wide and the
difference matters:

| Goal | Command |
|---|---|
| Stop just this one session | `systemctl --user stop soleur-agent-<pid>.scope` |
| Raise this one session's limits | `systemctl --user set-property --runtime soleur-agent-<pid>.scope MemoryHigh=infinity MemoryMax=infinity` |
| Change the limits for good | edit the four `readonly` values at the top of `memory-backstop.sh` |
| Stop **every** agent session on this machine | `systemctl --user stop soleur.slice` — **this kills them all**, including sessions with uncommitted work |

`--runtime` on the raise path is **mandatory**: without it, `set-property` writes
a permanent drop-in into `~/.config/systemd/user.control/`, which is exactly the
persistent mutation of the operator's own systemd configuration this hook is
designed never to make.

### Turning it off

`SOLEUR_DISABLE_MEMORY_BACKSTOP=1` disables it entirely. **If you set this you
are unprotected and nothing will tell you** — there is no periodic reminder, and
the only trace is `"reason":"disabled"` in `.claude/.memory-backstop.jsonl`.
