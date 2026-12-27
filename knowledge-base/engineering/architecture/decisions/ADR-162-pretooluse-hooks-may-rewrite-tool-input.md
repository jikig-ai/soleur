# ADR-162 — PreToolUse hooks may rewrite tool input, under a single-rewriter invariant

- **Status:** Accepted
- **Date:** 2026-08-03
- **PR:** #7167
- **Issue:** #7165
- **Related:** [ADR-156](./ADR-156-hook-stdin-is-model-controlled-and-untrusted.md) (the trust
  boundary this reads across), [ADR-157](./ADR-157-a-hook-that-cannot-parse-its-input-asks.md)
  (what a hook does when it cannot parse — this ADR carves the rewriter exception),
  `.claude/hooks/grep-rewrite.sh`, `.claude/hooks/UPDATED-INPUT-PAYLOAD-SHAPE.md`,
  `.claude/hooks/README.md` (§Hook contract, §Escape-hatch inventory)
- **Refuted cost models:** see
  `knowledge-base/project/learnings/2026-08-02-ps-named-it-2-1-220-so-a-grep-that-ate-the-box-read-as-a-claude-leak.md`
  — three pattern-cost heuristics were measured and refuted there. They are **linked, not
  restated**; the point of this ADR is the authority, not that history.

> **Ordinal.** Planned as ADR-155; renumbered to 158, 160, 161, and finally **162**. Five sibling
> PRs claimed the intended ordinal while this one was in flight — 155/156/157 before the first
> rebase, 158/159 before the second, #7194's ADR-160 during CI, and #7169's ADR-161 during the
> pre-merge conflict resolution. On a main this fast an ordinal is not reservable at authoring
> time; it is chosen as late as possible and swept as a unit across every citation.
> `scripts/check-adr-ordinals.sh` is the backstop that turns a missed sweep into a red check
> rather than a silent duplicate — it caught the third collision, and the fourth surfaced as a
> merge conflict in `model.c4` because the sibling cited its own new ADR there.

## Context

Claude Code's shell snapshot installs a bash **function** named `grep` that re-execs the `claude`
binary with `argv[0]=ugrep`. For patterns whose cost depends on literal reachability, ugrep built a
DFA that reached **9.5 GB RSS in 171 s at 99% CPU** against a single 21 kB file, froze a 31 GB
desktop, and killed six concurrent sessions (#7163).

Every guard this repo has is a **deny** gate. Denying the pathological patterns was tried first and
abandoned: three successive cost models were measured and all three were wrong in *both*
directions — denying UUID, ISO-timestamp and conflict-marker regexes that cost ~7 MB, while
allowing genuine blowups. The decisive refutation is that the same pattern with the same bound
product costs 7 MB or 1.67 GB depending only on whether its literal **occurs in the subject**,
which no static analysis of the command can know.

So the fix cannot be a decision about the command. It has to be a change to *what the command
runs* — which is an authority no hook in this repo had.

## Decision

**A PreToolUse hook MAY rewrite `tool_input`**, bounded by the clauses below. This ADR grants the
authority, not merely its first use.

1. **Single rewriter.** At most **one** hook source may emit `updatedInput`. Two rewriters for the
   same call have undefined precedence and one rewrite is silently discarded. Enforced by a
   one-entry allowlist in `.claude/hooks/hookeventname-coverage.test.sh`; a second goes RED
   pointing here.
2. **Never emit `permissionDecision`.** Not at any depth, and no top-level `decision` / `continue`.
   An `allow` from this hook would bypass the permission system for every Bash call carrying a
   `grep` substring — measured at roughly half of them.
3. **Build from the whole `tool_input`.** `updatedInput` **REPLACES** `tool_input`; it does not
   merge (measured — see below). Emitting only the changed key silently drops `timeout`,
   `run_in_background`, `description` and `sandbox`.
4. **Idempotent.** Applying the rewrite to its own output must be a fixed point.
5. **Fail open at `exit 0`.** A PreToolUse hook exiting non-zero blocks the call. A rewriter runs
   on 100% of calls, not just the ones it acts on, so every exit path is 0 and the worst failure it
   can produce is "no rewrite happened".
6. **Permission matching happens on the ORIGINAL command.** Measured. Rewriting cannot be used to
   dodge a deny rule, and cannot be used to satisfy an allow rule either.
7. **A rewriter does not ASK.** [ADR-157](./ADR-157-a-hook-that-cannot-parse-its-input-asks.md)
   requires a hook that cannot parse its input to escalate. That rule protects *guards*: a
   disarmed guard is a missing safety check. A disarmed rewriter is a missing optimization, so
   escalating would spend an operator prompt on a non-event. The fault is still recorded — the
   shared helper emits `hook-input-<reason>` carrying `hook=grep-rewrite`.

### The mechanic

The hook prepends a `grep()` redefinition and leaves the command **byte-identical**:

```
grep(){ …command grep… }; <original command, untouched>
```

Bash resolves the name at execution time. Nothing is parsed, so nothing can be mis-parsed.

## Measurements

Measured 2026-08-03 in an isolated `claude -p` (2.1.220) against a throwaway `--settings` file;
full evidence in `knowledge-base/project/specs/archive/20261013-051752-feat-7165-grep-rewrite-updatedinput/`.

| Question | Result |
|---|---|
| Does `updatedInput` apply with no `permissionDecision`? | yes |
| Does a sibling `deny` still beat `updatedInput`? | **yes — deny wins** |
| Does `updatedInput` merge or replace `tool_input`? | **replaces, wholesale** |
| Is the rewritten command re-submitted to PreToolUse? | **no** — one invocation per call |
| Do permission rules match pre- or post-rewrite? | **pre** (the original) |
| Does a hook killed by its `timeout` block the call? | **no** — the command still ran (probed with a 30 s hook at `timeout: 3`) |

The replace-not-merge result is the one that shapes the implementation: a hook emitting
`updatedInput: {"command": …}` against a call carrying `run_in_background: true`, `timeout: 45000`
and a `description` dropped all three, and the command ran in the **foreground**.

**Corpus replay.** 12,057 unique real Bash commands from session transcripts. Every rewrite differed
from its original by exactly the prefix, byte-for-byte, remainder unchanged. **Zero commands were
corrupted.** 4 (0.03%) were *declined* — each contains a literal RS byte (0x1E), the field separator
`lib/hook-input.sh` uses, so the shared parser correctly reports a boundary forge and the hook fails
open. All four are fixtures from the PR that authored that parser. A decline leaves the command
untouched; it is a missed optimization, not a defect.

**Rewrite-inertness.** 144 (sibling hook, command) pairs: the original and the prefixed form produce
**identical decisions** from every other PreToolUse Bash hook. No sibling's trigger regex contains a
`grep` token, so nothing flips — this measurement makes that an enforced property rather than an
accident.

## Accepted divergences

The shim passes `-G --ignore-files --hidden -I --exclude-dir={.git,.svn,.hg,.bzr,.jj,.sl}` to
ugrep. The replacement passes `-I --exclude-dir={…the same six…,node_modules,dist,.next}` to GNU
grep. `-G` is GNU grep's default and `--hidden` names behavior GNU grep already has, so both drop as
no-ops. Measured against **real ugrep** (capped) on a synthesized tree containing `.git`, a binary
file, a gitignored dir and hidden files:

1. **`.gitignore` is no longer respected.** `--ignore-files` has no GNU grep equivalent. Gitignored
   files outside the excluded dirs now appear in results. **This includes files a repo hides on
   purpose** — `.env`, local credential files, build logs — whose contents could previously not
   surface in a recursive grep and now can, landing in the agent transcript and the model's context.
   On a public repo that content can reach a PR or issue body. Accepted: GNU grep's behavior is the
   POSIX-standard one and the one the flags on screen describe, whereas the shim's silent
   `.gitignore` filtering was itself a surprise that has bitten this repo before (`grep -z` no-op,
   2026-05-29). Operators who need the old scoping should pass an explicit path or `--exclude` — except for
   `.env` itself, which divergence 4 now excludes on both paths.

   **On `--exclude=.env` — the measurement was right and the first conclusion drawn from it was
   wrong.** GNU grep applies `--exclude` to command-line file arguments too, so it also suppresses an
   *explicit* `grep SUPABASE .env` (rc=1, empty, silent — measured). That was initially read as
   disqualifying, on the grounds that it "leaves no way to read the file at all". A second reviewer
   pointed out the premise is inverted: `.claude/settings.json` **already denies** `Read(**/.env)`
   and `Read(**/.env.*)`, so having no in-agent way to read `.env` is the repo's *declared posture*,
   not a loss the exclude would introduce. Under that posture recursive grep was an unguarded bypass
   of an existing deny. The excludes were therefore **adopted** — see divergence 4 — with their
   limits stated rather than the flag being sold as a general secret control.

2. **`node_modules`, `dist` and `.next` are now excluded UNCONDITIONALLY** — including in a repo that
   *commits* them, where ugrep would have searched them. Routine for a published npm package shipping
   `dist/`. This is a second semantic delta, not a free compensation for (1); an earlier draft of
   this ADR called (1) "the ONE semantic divergence" and review measured that false.

3. **A bare directory argument whose basename is an excluded name returns nothing.**
   `grep -r PAT node_modules` is empty; `node_modules/`, `node_modules/pkg` and an explicit file
   path all work. `./node_modules` does **not** work. For the six shim excludes this is already
   today's behavior; it is new only for the three build dirs. Workaround: a trailing slash. The
   failure is silent — rc=1 with no stderr, byte-identical to "the pattern genuinely is not there".

4. **`.env` (exact name) is excluded from the non-bypass arm — a REDUCTION, not a closure.**
   `.claude/settings.json` already denies `Read(**/.env)` / `Read(**/.env.*)`, so recursive grep was
   an unguarded bypass of a deny the repo had declared, and dropping `--ignore-files` widened that
   bypass from deliberate to incidental. This closes the single modal case, `grep -rn KEY .` in a
   repo containing a `.env`.

   It is **not** a general secret control, and an earlier draft of this ADR claimed more than it
   delivers. Four measured evasions, each now asserted as a named LIMIT fixture in
   `grep-rewrite.test.sh` so a future change cannot silently claim to have closed them:

   1. **`--include` wins.** GNU grep evaluates `--include`/`--exclude` in **argv order, last match
      wins**, and these excludes are *prepended* — so every user flag sits in the winning position.
      `grep -rn KEY . --include=.env` dumps the file. Appending after `"$@"` was considered and
      rejected: a user `--` terminates option parsing, so trailing flags would be read as file
      operands. A grep flag cannot express this guard safely.
   2. **`--exclude` matches the link NAME, never the target.** With a symlink to `.env`,
      `grep -Rn KEY .` reads it. `-R` is not one of the 12 bypass arms.
   3. **The 12 bypass arms** receive `command grep "$@"` with no excludes at all.
   4. **Only the exact name `.env`.** `.env.local` and siblings remain reachable.

   The glob form `--exclude=".env.*"` was tried and **reverted**: it excluded the tracked,
   deliberately-published `.env.example` files (2 in this repo), breaking a committed test fixture
   and two committed plan acceptance criteria — and `grep -c` then prints *nothing* rather than `0`,
   so a script doing `n=$(grep -c …); [[ "$n" -ge 1 ]]` hits a bash arithmetic error instead of a
   clean false. Real collateral on legitimate work, for a control already defeated three other ways.

   The durable fix is egress-side, not ingress-side: **#7223**.

5. **Path rendering.** ugrep prints `src/a.ts` where GNU grep given `.` prints `./src/a.ts`.
   Cosmetic, but real for a script parsing the output.

6. **Bash syntax-error line numbers shift** by the prefix, since it occupies the first line. The
   command itself is unchanged; only the reported coordinate moves. Measured across 16 hostile
   command shapes, this was the ONLY observable difference, and only on input that is a syntax
   error in both arms.

### Performance: this is a net SLOWDOWN versus today, not a speedup

The plan's D3 benchmark compared *new-with-excludes* against *new-without-excludes*. That answers
"are the three excludes worth adding" (decisively yes) and **does not** answer "is this faster than
today", because neither arm was the shim. The three-arm measurement, interleaved, on this repo
(101,110 files, 87,988 under `node_modules`):

| arm | median | range |
|---|---|---|
| **today** — ugrep `--ignore-files` | **243 ms** | [212, 321] |
| **new** — GNU grep + the three excludes | **548 ms** | [332, 611] |
| new — without the three excludes | 3,179 ms | [3001, 3541] |

Ranges for the first two are disjoint: **a ~2.25× regression**. Decomposed, at an *identical file
set* GNU grep is 4.0× slower than ugrep (~1.9× of that is ugrep's threading), so the dominant term is
the single-threaded-engine swap — **not** the `.gitignore` loss. In a repo whose `.gitignore` covers
a heavy directory outside the three (Rust `target/`, Python `.venv/`, `.terraform/`, `coverage/` —
this repo lists several), the regression measured **~5.7×** (78 ms → 448 ms).

**Accepted.** Both arms are sub-second, and the trade buys elimination of a 9.5 GB DFA blowup that
froze a 31 GB desktop and killed six sessions. The three excludes are what keep the regression
bounded; they do not buy parity. Deriving the exclude list from `git check-ignore` instead of a
static list would close both (2) and much of the regression, and is a design change with its own
cost — tracked separately rather than smuggled in here.

Bypass-flag calls diverge in none of these ways: all 12 of the shim's bypass arms are mirrored
byte-exact and receive `command grep "$@"` with no injected flags — exactly what they receive today.

## Alternatives considered

- **Deny the pathological patterns.** Refuted three times by measurement; see the linked learning.
  The cost is not a function of the pattern alone.
- **Parse the command and splice `command grep` over each `grep` token** (this plan's v1). A
  5-agent panel reproduced **seven** corruption failures, four of which break commands that work
  today: quoted data containing the word, `git grep`, `pgrep`, `xargs grep`, brace expansion,
  heredoc bodies, and byte-vs-character offset desync. It also could not fix `G=grep; $G …` or
  `eval "grep …"`. The prefix design dissolves all seven — the command is never edited — and solves
  both residuals for free, because those forms resolve the name through the shell too.
- **A memory cap (cgroup `memory.max`) instead.** Complementary, not a substitute, and tracked
  separately in #7166, **which landed the same day** (systemd `StartTransientUnit` + a shared
  `soleur-agents.slice`). The two controls are complementary and fail independently: this ADR's
  rewrite is *lexical* (it holds wherever bash resolves the name), the slice is a *bound* (it holds
  regardless of lexical coverage). Neither supersedes the other.
- **Observe-only permanently.** The soak mode is retained behind
  `SOLEUR_GREP_REWRITE_OBSERVE=1`, but shipping it as the steady state leaves the freeze
  reachable.

## Consequences

- Roughly half of all Bash commands carry a ~470-byte prefix. Accepted; transcript noise only.
- A command that inspects `type grep` or defines its own `grep` sees ours. Ours is overridden by any
  later user definition. Vanishingly rare.
- **Kill switch:** `SOLEUR_DISABLE_GREP_REWRITE=1`, read as the hook's first executable statement,
  before any subprocess or library sourcing. Recorded in §Escape-hatch inventory.
- Telemetry ids are `grep-rewrite-*`, exempted from the weekly aggregator's orphan gate — an
  untagged id exits it 5 and, on the post-write path, skips jsonl rotation.

## Amendment 2026-10-01 (ADR-264)

[ADR-264](./ADR-264-generated-operator-scripts-are-agent-run-in-stages.md) adds a second named
PreToolUse rewriter: `plugins/soleur/hooks/operator-stage-approval.sh`, the hook that mints a
one-time approval receipt for a generated operator script's production write and rewrites the
command to carry the receipt's nonce. The text above is the dated record and is unchanged; this
section records what the single-rewriter authority now permits, and what stays forbidden.

1. **Clause 1 (single rewriter) is widened to two NAMED rewriters, not to "any".**
   `grep-rewrite.sh` and `operator-stage-approval.sh` are the only hook sources that may emit
   `updatedInput`. A third still goes RED in `.claude/hooks/hookeventname-coverage.test.sh`, whose
   allowlist is now exactly these two entries.
2. **Precedence against `grep-rewrite.sh`.** Two rewriters on one call have undefined precedence,
   so their predicates must be disjoint. The approval hook acts only on one simple command,
   `[cd <dir> &&] bash <script> --stage <s> --apply --plan-digest <d> [--rotate-token]`, with no
   pipe, `;`, trailing `&&`, substitution, redirect or glob. The grep rewriter acts on a command
   containing a `grep` token. A command that is a single simple apply command therefore does not
   carry the `grep` shape the grep rewriter keys on, and the two do not both fire. If both would
   fire on one call (an apply command that also contains a `grep` token), the approval hook
   **denies** with the accepted form rather than composing, because a second `updatedInput` would
   silently discard one rewrite and the human would approve a string that is not the one that
   runs.
3. **Clauses 4 (idempotent) and 5 (fail open) are carved out for an approval hook.** A grep
   rewriter that fails is a missing optimisation, so it fails open. An approval hook that fails
   open for a candidate command is a missing acknowledgement, so it **fails closed for a
   candidate**: when it cannot parse a candidate it emits a `deny`. It never fails closed for a
   non-candidate. A prefilter returns at `exit 0` before `jq` is needed, so a machine without `jq`
   is not denied every Bash call. The rewrite is not idempotent either: applying it to its own
   output (a command that already carries the nonce variable name) is a `deny`, not a fixed
   point.
4. **Clause 2 (never emit `permissionDecision`) and clause 7 (a rewriter does not ASK) are
   carved out for an approval hook.** The approval hook emits a permission decision **alongside**
   `updatedInput`: `ask` on an interactive entrypoint and `defer` when headless (resumed
   interactively, where it asks). It never emits `allow` (an earlier draft allowed on a resume
   marker; review removed it because a settings `env` block can set one without a person). It
   emits `deny` under `bypassPermissions`, `dontAsk`, `auto`, or an unknown mode. The reason
   clause 2 gave for forbidding a decision, an `allow` that bypasses the permission system for a
   large share of Bash calls, does not apply: the approval hook acts on a narrow candidate set
   and never allows. Measured 2026-10-01 on Claude
   Code 2.1.287 (`.claude/hooks/DEFER-DECISION-PAYLOAD-SHAPE.md`, "Operator stage approval"): the
   hook's `ask` still prompts under an allow rule matching the original command and under
   `bypassPermissions`.
5. **Clauses 3 and 6 stand.** The hook builds `updatedInput` from the whole `tool_input`
   (replace, not merge), and permission rules still match the ORIGINAL command, which is why the
   hook's own decision is the control and an allow rule is not.
6. **Scope of the carve-out.** It applies to approval hooks whose output is a permission decision
   bound to one exact command. A rewriter that only optimises a command (the grep rewriter, any
   future one) keeps clauses 2, 4, 5 and 7 as written.

## Amendment 2026-11-30 (#13172)

Divergence 4.1 above says GNU grep takes the last match. That holds only for a file that matches some
`--include`/`--exclude`. A file that matches **none** is decided by the **first** such option: first an
exclude, and it is searched; first an include, and it is not. The injected `--exclude=.env` was always
first, so a caller's `--include=GLOB` restricted nothing and nothing was printed about it. The dated
text above is unchanged.

1. **Decision.** When the first filter option the caller passes is an include, the hook injects
   `--include=.env --exclude=.env`; otherwise it injects `--exclude=.env` as before. The include sets
   the default for unmatched files, and `.env` matches both injected options, so the exclude after it
   wins. `"$@"` is never edited, so a caller's `--` keeps its meaning.
2. **How the hook decides.** One pass over the arguments. A `--` or an exclude seen first decides against the
   pair; an include seen first decides for it. Option values are skipped, separate and attached. Only
   the options whose value can be any string are listed (`-e`, `-f`, `--regexp`, `--file`, `--label`,
   `--exclude-dir`, `--group-separator`): grep rejects a filter-like value for the others (2.5.4 accepts any
   `-X` value, see item 5). The prefix
   grows from 468 to 747 bytes. It stays POSIX plus `local`.
3. **Rejected.** Post-filtering the output changes `-l`, `-c`, `-o`, `-q` and exit codes. Rebuilding
   the arguments needs arrays (a syntax error in dash) or a `set --` rotation (47 s in
   bash at 5,000 operands). Dropping the exclude whenever an include appears loses the guard on a misread.
4. **Limits 1 to 4 of divergence 4 are unchanged** and stay asserted as LIMIT fixtures. A differential
   fuzz of the shipped function (GNU grep 3.12; 13,800 argvs in bash 5.3, 900 in `bash --posix`, 1,200
   in dash; LIMIT 1 globs not generated) found no call where it lists `.env` and the old one does not,
   and no file list other than native grep's minus `.env`. The old function differed on 318 of the
   12,000 argvs of the largest run.
5. **Accepted residues**, with no `.env` content listed:
   - a wrong file list: `--exclude-from` naming a file with no patterns (empty or blank lines only)
     before `--include`, which is the over-report of before; `POSIXLY_CORRECT` with `--include` after
     an operand; bash `shopt -s nocasematch`, under which a short cluster ending in `E` or `F` takes
     the next argument as its value; GNU grep 2.5.4, which accepts a filter-like `-X` value. These can
     over- or under-report;
   - a caller that makes `_sgr_s` or `_sgr_i` readonly: an error is printed, and then the rest of the
     command is aborted (always in dash, even on a call with no include) or, in bash, grep can run
     with a wrong, possibly empty, file list. `set -k` with `set -u` aborts. A caller that redefines
     `local`, or presets these names and uses `set -k`, or gives them an attribute under
     `localvar_inherit`: a wrong file list is possible;
   - `grep -q` with a caller include that itself matches `.env` (LIMIT 1) can read a `.env` file, given
     as an operand or found by recursion, that the old function stopped before, so the exit status can
     reflect it.

   Of the GNU versions measured (2.5.4, 2.6.3, 2.9, 2.10, 2.12, 2.14, 2.20, 2.21, 3.8, 3.11, 3.12),
   only 2.12 (2012) lists `.env` with the pair. Every other version, zsh and BSD grep are unmeasured.
