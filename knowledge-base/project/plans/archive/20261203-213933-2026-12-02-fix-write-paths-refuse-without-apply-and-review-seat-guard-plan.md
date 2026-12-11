---
title: "fix: write paths refuse without --apply; report-only review seats run under a required credential-strip prefix"
date: 2026-12-02
slug: fix-write-paths-refuse-without-apply-and-review-seat-guard
branch: feat-one-shot-13331-write-path-refusal
issue: 13331
closes: [13331]
type: bug
lane: single-domain
domain: engineering
brand_survival_threshold: single-user incident
---

# fix: write paths refuse without --apply; review-seat guard

## Enhancement Summary

**Deepened on:** 2026-12-02. **Agents:** security-sentinel (bypass and false-deny surface), learnings-researcher; gates 4.6/4.7/4.8/4.11/4.12 run mechanically (pass).

### Key Improvements

1. The prefix closes git's own logins, both on this host and on customer hosts: ssh keys, global, system and injected `credential.helper`, `GIT_ASKPASS`, `BASH_ENV`. Measured.
2. RS-SHELL is precise in both directions. It still denies an argv0 taken from a variable, an unquoted glob, an interpreter whose script path comes from a variable, and a `{}`/xargs placeholder. Its `-c` rule now applies only to shells, so `uniq -c` and `git -c` are no longer denied, and it never re-reads the words after `--`.
3. The wrapper scan replaces the proposed table move. A parity row keeps the seat guard's wrapper list a superset of the destructive guard's list.
4. RS-REASSIGN is back in a narrow form, for the careless retry after `gh` fails. The guard never defers, because a deferred call silently ends a subagent.

## Overview

On 2026-12-02 a report-only review seat (`soleur:engineering:review:security-sentinel`, PR #13316's
verification pass) ran `L=$(ls scripts/*trace*lint* scripts/lint-*trace* | head -1); bash "$L"`.
`$L` resolved to `scripts/lint-shell-trace-credential-refusal.baseline.txt`, a list of 18 script
paths, so bash executed each one with no arguments under the session's live `gh` and `doppler`
logins. Three of them ran a production write with no arguments. A second seat on PR #13340 ran
`git init`/`git add`/`git commit` in the live worktree because a bare `cd "$SBX"` did not carry to
its next call.

This plan closes both halves:

1. **No-argument write paths refuse.** Five scripts (the three that fired plus two the census found)
   print usage and exit 64 unless given `--apply` (or, for `rule-audit.sh`, `--dry-run`).
2. **Report-only review seats are confined mechanically.** A new plugin PreToolUse hook denies any
   Bash call from a `soleur:engineering:review:*` seat that does not start with a fixed
   credential-strip prefix, that reaches the network or a credential CLI, that runs a shell on a
   non-literal or non-`.sh` operand, or that is only a `cd`.
3. **A PIR** records the incident.

## Research Insights

### Premise Validation

- #13331 OPEN, no closing PR; linked/body PR probes surfaced only #13316 and #13340, neither touches
  a planned file (citations). Overlap preflight: `SOLEUR_OVERLAP exit=0 prs=none`.
- The three scripts exist on `origin/main` and run their write path on direct exec (read:
  `provision-operator-digest-repo.sh:145-147`, `infra-config-red-alert.sh:262-264`,
  `seccomp-unenforced-alert.sh:94-96`). No direct-exec caller exists (`git grep`); both alert scripts
  are SOURCED by `.github/workflows/apply-deploy-pipeline-fix.yml` (`:1928`, `:2223`).
- The incident seat's type is `soleur:engineering:review:security-sentinel` (transcript
  `agent-ab001ea840f971898.meta.json`); the exact command is quoted in the Overview.
- Claude Code docs (code.claude.com/docs/en/hooks, via context7): PreToolUse input carries
  `agent_type` (plugin-scoped, e.g. `soleur:engineering:review:security-sentinel`) inside a subagent.
- Measured: with `GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK` unset and
  `GH_CONFIG_DIR=DOPPLER_CONFIG_DIR=/dev/null/soleur-seat`, `gh auth status`, `gh api user` and
  `doppler secrets get` all exit 1 before reading any login (`not a directory`); live `gh auth status`
  exits 0 (control).

### Property List

- P1. Running any of the five write-capable scripts with no arguments performs no write and exits 64.
- P2. The sourced use of the two alert scripts is unchanged (same function, same fail-open contract).
- P3. A review seat's Bash call cannot authenticate to GitHub or Doppler, even inside a repo script
  it runs.
- P4. A review seat cannot execute a shell on a path taken from a variable, a data file or stdin.
- P5. A review seat cannot reach the network through the named clients.
- P6. A review seat that tries a lone `cd` is told to use one call.
- P7. The incident is recorded (PIR).

### Cut List

- Rewriting seat commands via `updatedInput` (credential strip injected by the hook) → P3 → cut:
  ADR-162 clause 1 allows one rewriter per call and `grep-rewrite.sh` already rewrites every call
  containing `grep`; the required-prefix deny buys P3 with no rewrite (CTO ruling F1 revised).
- Deleting the alert scripts' unused direct-exec block → P1 → cut: a no-arg run would then exit 0
  silently, which a seat reads as success (CTO F4).
- Brief-only seat restrictions → P3-P6 → cut: the incident brief already said "REPORT ONLY"; prose
  is not enforcement.

### Files, learnings, conventions

- Lexer to reuse: `plugins/soleur/hooks/lib/shell-argv.pl` (argv records with per-word `q`/`x` flags;
  `bash "$L"` lexes to `bash` + operand flagged `qx`). Sibling guard and test shape:
  `plugins/soleur/hooks/destructive-command-guard.sh`, `plugins/soleur/test/destructive-command-guard-hook.test.sh`.
- `scripts/lint-shell-trace-credential-refusal.py --changed` (ci.yml:611) bypasses its baselines, so
  every edited script must carry the xtrace refusal (Rule A) and, where it curls with a credential,
  transport confinement + destination pin (Rule D). Model: `apps/web-platform/infra/ci-deploy.sh:123`
  (`^o[0-9]+\.ingest\.(de\.|us\.)?sentry\.io$`, blank on mismatch).
- Learnings: `security-issues/2026-12-02-a-token-guard-spelled-outside-every-census-reproduced-the-9972-class-a-third-time.md`
  (items 3 and 9 are this incident); `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md`.
- ADR-157 (a guard that cannot parse its input asks), ADR-162 (single rewriter), ADR-256 (scoped
  parse-failure deny precedent), ADR-277 (destructive guard).

### Deepen-plan learnings (2026-12-02)

- A hook that DEFERS a Bash call silently ends a subagent; a `permissionDecision: deny` returns the
  reason to the model, which continues (`2026-10-19-a-hook-deferred-bash-call-silently-ends-a-subagent…`,
  `2026-10-04-an-allow-list-of-line-shapes…`). The guard therefore only ever emits `deny` or nothing,
  never `ask`/`defer` inside a seat; Phase 3 step 0's live capture also runs one denied call and checks
  the seat's transcript continues (no `hook_deferred_tool` attachment).
- Registration is proven from hook records, not silence (`2026-10-05-a-hook-event-with-no-command-field…`):
  the capture run's transcript must show the guard in `hookInfos`.
- Devin loads `.claude/settings.json`-style hooks and its shell tool is `exec`
  (`2026-09-15-devin-dual-hook-registries…`): the guard re-gates `tool_name == "Bash"` in its body and
  takes the `skip` disposition like `destructive-command-guard.sh`.
- Grok aliases double-fire exact-name twins (`2026-09-11-grok-hook-aliases…`): parity rows assert one
  registration, not a twin.
- Tests run each script against stubs and assert rc 64 with an empty stub log; none grep the source for
  `--apply` (`2026-10-31-a-pattern-grep-guard-is-satisfied-by-dead-branches…`).
- Not applied: "deny every unknown argv0 in a seat" (`2026-10-12-a-closed-world-shell-parser…`). Seats
  legitimately run many tools (`rg`, `jq`, `npx`, `python3`), and the property is about named network
  clients and shells; the wrapper word-scan has no recursion, so no step budget is needed.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| "Three write paths run with no arguments" | Census of the other 15 baselined scripts found two more: `sync-ci-ssh-access-token.sh` writes two prd_terraform Doppler secrets with no args when `terraform output` resolves; `rule-audit.sh` files an issue with no args when `GH_TOKEN` is exported | Fold both in (CTO F5) |
| "Run report-only seats with GH_TOKEN/DOPPLER_TOKEN unset" | A hook cannot change a subagent's environment; the login is in `~/.config/gh` and `~/.doppler`, not only env | Required prefix also points both config dirs at `/dev/null/soleur-seat` (measured dead) |
| "Seats need no gh" | `test-design-reviewer.md:107` and `observability-coverage-reviewer.md:49-51` prescribe gh/doppler reads | Amend both: the review lead fetches and passes the data in the brief (CTO F2) |
| Editing the three scripts is self-contained | `--changed` lint forces xtrace refusal on all five and Rule D on the two Sentry curls | In scope; baselines shrink |

## Decisions

Recorded in `knowledge-base/project/specs/feat-one-shot-13331-write-path-refusal/decision-challenges.md`.

- F1: deny-only guard, required credential-strip prefix, no `updatedInput` (Ruled by CTO agent, 2026-12-02).
- F1-parse: unparseable command inside a matched seat → deny (scoped ADR-157 exception, like ADR-256); unparseable hook envelope → ask (ADR-157 unchanged).
- F2: scope `^soleur:engineering:review:` only; amend agent definitions that prescribe gh/doppler.
- F3: deny list below; deny lone `cd`.
- F4: uniform `--apply`; `-h/--help` exit 0; else usage + exit 64; alert scripts gate only the direct-exec block.
- F5: fold in `sync-ci-ssh-access-token.sh` and `rule-audit.sh`.
- F6: sourced-safe xtrace arm `return 78 2>/dev/null || exit 78`; Rule D per ci-deploy.sh on both Sentry curls.

## Design

### The required prefix (exact bytes)

> **Superseded in review round 1 (2026-12-02).** The block below is the plan-time prefix and is NOT
> what the hook accepts: a seat that copies it is denied on every call. The canonical bytes are the
> hook's `PREFIX` constant, quoted in ADR-339 Decision 2. The round-1 prefix also moves `HOME`, the
> XDG directories and the D-Bus address and resets git's credential helpers through
> `GIT_CONFIG_COUNT` instead of unsetting it; the paragraph after the block is kept as history.

```text
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT BASH_ENV ENV; export GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1;
```

Single-sourced as a constant in the hook; the deny reason prints it verbatim so the seat can retry.
Matching is the bytes above (ending at `;`) followed by one or more of space, tab or newline, so a
seat that breaks the line after the prefix is not denied (plan-review: DHH 6, Kieran 7).
`GIT_SSH_COMMAND=false` and `GIT_CONFIG_GLOBAL=/dev/null` close git's own logins, which reach a
repo script the seat runs: `~/.ssh/id_*` keys (OpenSSH ignores `SSH_AUTH_SOCK` being unset) and any
global `credential.helper`. The repo-local helpers in `.git/config` call `gh`, which the config-dir
lines already kill. There is no `/etc/gitconfig` on this host (measured), but the plugin ships to
customer hosts, so `GIT_CONFIG_NOSYSTEM=1` closes the system file too. `GIT_CONFIG_PARAMETERS` and
`GIT_CONFIG_COUNT` could inject a `credential.helper` past `GIT_CONFIG_GLOBAL`; `BASH_ENV`/`ENV` are
sourced by every `bash x.sh` the rules allow; `GIT_ASKPASS` and `GITHUB_ENTERPRISE_TOKEN` are further
login channels (deepen security pass, finding 7). Plan-review: DHH 1, simplicity 1.

Residual, recorded in ADR-339 rather than closed: the netrc file (git over https reads it; present and
EMPTY on this host, measured 2026-12-02; no env var disables it short of moving `HOME`); credential
env vars outside the unset list (none on this host's session matched `TOKEN|KEY|SECRET|PAT|AUTH`
for GitHub or Doppler, names-only listing 2026-12-02); network that goes through no named client
(`npx`/`npm` package fetches, `node -e fetch`). The property is about logins and named clients.

Hooks receive the ORIGINAL `tool_input`: Claude Code runs all matching PreToolUse hooks in parallel
on the same input, so `grep-rewrite.sh`'s `updatedInput` preamble is never seen by this guard
(Kieran 9). Phase 4 verifies this on the real host with the envelope capture.

### Guard rules (`plugins/soleur/hooks/review-seat-guard.sh`, `^Bash$`)

Out of scope (exit 0, no output): no `agent_type`, or `agent_type` not matching `^soleur:engineering:review:`.
The scope string is confirmed against a REAL envelope before the guard is written (Phase 3 step 0,
Kieran 3): a guard keyed on a string the host never sends allows everything while every synthetic
row passes.
Inside scope, every outcome is `deny` with a rule id in the reason, or no output (allow by default flow):

| Rule | Denies |
|---|---|
| RS-PREFIX | command does not begin with the exact prefix bytes |
| RS-NET | argv0 (after the SHARED wrapper unwrap, below) in {gh, doppler, curl, wget, nc, ncat, ssh, scp, sftp, terraform, tofu}; `git` (after `-C`/`-c` globals) with `push`, `fetch`, `pull`, `clone`, `ls-remote`, `remote update` |
| RS-SHELL | argv0 whose flag CONTAINS `x` (a command name from a variable, `$(…)` or a file read; `"$L"` lexes as `qx`, so test containment, not equality); argv0 or a shell's script operand with an UNQUOTED glob character (`*?[`; the lexer flags globs `-`, so `bash t/*.test.sh` would run whichever file sorts first); argv0 in {bash, sh, zsh, dash, ksh, source, .} whose script operand is absent (stdin/pipe/here-doc), carries `x`, or does not end `.sh`; a shell argv0 with a short-option cluster containing `c` (`-c`, `-ec`, `-lc`) — `-c` on any other command (`uniq -c`, `grep -c`, `wc -c`, `git -c`) is NOT a shell flag; a shell with `-l`/`--login`/`-i`; argv0 in {python, python3, node, perl, ruby, bun, deno, tsx} whose script operand carries `x` (`python3 "$f"`; `python3 scripts/x.py`, `python3 -c …`, `node -e …` stay allowed); `eval`; `sudo`/`su`; `xargs` or `find -exec/-execdir/-ok` whose command word is absent, is `{}` or the `-I` placeholder, or is a shell |
| RS-REASSIGN (narrow) | after the prefix, an assignment, `export`, `unset`, `env NAME=` or `env -u NAME` naming one of the prefix's variables — the careless retry after `gh: not logged in` (`GH_CONFIG_DIR=~/.config/gh bash x.test.sh`), deepen security finding 9 |
| RS-CD | the non-prefix part is only `cd`/`pushd` commands |
| RS-PARSE | the lexer exits non-zero (2 or 3) or prints neither OK nor E |

Wrappers, without a second grammar: when a record's argv0 is a wrapper (`sudo doas env command nohup
time timeout nice rtk xargs find stdbuf exec builtin setsid ionice flock`), RS-NET and RS-SHELL scan EVERY later word for a denied
command name instead of parsing the wrapper's options. This can over-deny (`timeout 10 grep gh` →
deny; the seat drops the wrapper). (The plan's "never under-deny" claim was false and was dropped
in review round 1; the residuals are in ADR-339.) A parity row reads the wrapper names out of
`destructive-command-guard.sh`'s `decide_walk` case arm and fails if the seat guard's list is not a
superset, so the two lists cannot drift (DHH 3, simplicity 4). Deepen-plan replaced the plan-review
"move the table to `hooks/lib/`" with this: `wrap_skip` is 147 lines (`:1065-1211`) entangled with
the `cd` simulation (`WCD*`), and `destructive-command-guard-mutation.test.sh:357` (M9a) mutates its
text in place, so a move rewrites a safety guard's mutation suite for no added coverage.

RS-REASSIGN was cut at plan review as adversarial-only (DHH 4, simplicity 2) and is reinstated in a
narrow form at deepen: the security pass named the careless case (a seat retrying with the real config
dir after `gh` fails), and the narrow form has neither defect Kieran 4/5 found in the broad one (it
names only the prefix's own variables, so `L=$(ls x)` and `SBX=$(mktemp -d)` pass). Login shells and
`sudo`/`su` stay in RS-SHELL.

No `--` retry: unlike `destructive-command-guard.sh`'s `decide_walk` tail loop, the seat guard never
re-reads the words after `--` as a command (`git diff origin/main -- "$f"`, `grep -rn -- curl scripts/`
must pass). RS-NET finds the git subcommand as the first word after git's global options (`-C`/`-c`/
`--git-dir`/`--work-tree`/`--namespace` take a value; any other `-…` word is skipped), and denies
{push, fetch, pull, clone, ls-remote, submodule, lfs} and `remote` followed by {update, show, prune}.

Kill switch: `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` (first statement, like ADR-277's guard). It is an
environment variable, so no file-based check can see it set; the hook prints nothing when it fires.
Non-goal (ADR): an adversarial seat. The guard is a seatbelt against accidental credentialed or
networked execution; it is not a sandbox.

### Write-path gates

| Script | No args / unknown | `-h`/`--help` | Write form |
|---|---|---|---|
| `plugins/soleur/skills/operator-digest/scripts/provision-operator-digest-repo.sh` | usage, exit 64 | usage, exit 0 | `--apply` |
| `scripts/infra-config-red-alert.sh` (direct exec only) | usage, exit 64 | usage, exit 0 | `--apply <detail> [reach]` |
| `scripts/seccomp-unenforced-alert.sh` (direct exec only) | usage, exit 64 | usage, exit 0 | `--apply <detail>` |
| `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` | usage, exit 64 | usage, exit 0 | `--apply` |
| `scripts/rule-audit.sh` | usage, exit 64 | usage, exit 0 | `--apply` (writes when `GH_TOKEN` set, as today); `--dry-run` = today's preview |

Callers updated: `.github/workflows/rule-audit.yml:44` → `--apply`; `scripts/test-jaccard-duplicates.sh:85,115` → `--dry-run`, plus a positive assertion at `:115` that the dry-run printed its report (its `assert_not_contains` passes on empty output, Kieran 10); `knowledge-base/project/learnings/2026-05-03-rule-audit-issue-remediation-worked-example.md:54,67` → `--apply`.
Alert suites invoke the direct-exec form (`scripts/infra-config-red-alert.test.sh:96,158,167,177`;
`run_alert` at `:89`), so they gain `--apply` at those call sites; that is why F4 keeps an `--apply`
write form instead of a bare refusal (DHH 5 not applied). Their fixture `SENTRY_INGEST_DOMAIN=sentry.example`
(`:94`) fails the new pin, so it becomes `o1.ingest.sentry.io` and the Sentry rows assert the pinned
host reached the curl stub; a separate row asserts a non-matching domain is blanked (no curl call).
Every pre-existing assertion is kept; only the invocation and that fixture change (Kieran 1).

## Files to Edit

- `plugins/soleur/skills/operator-digest/scripts/provision-operator-digest-repo.sh` — arg gate; unconditional xtrace refusal.
- `scripts/infra-config-red-alert.sh` — direct-exec gate; sourced-safe xtrace arm; Rule D (curl `--disable --noproxy '*'`, domain/project pins).
- `scripts/seccomp-unenforced-alert.sh` — same as above.
- `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` — arg gate; unconditional xtrace refusal.
- `scripts/rule-audit.sh` — `--apply`/`--dry-run` gate; xtrace refusal; usage header.
- `.github/workflows/rule-audit.yml` — pass `--apply`.
- `scripts/test-jaccard-duplicates.sh` — pass `--dry-run`.
- `scripts/lint-shell-trace-credential-refusal.baseline.txt` — drop the five entries.
- `scripts/lint-shell-trace-credential-refusal-d.baseline.txt` — drop the two alert scripts.
- `plugins/soleur/test/operator-digest-provision.test.sh`, `scripts/infra-config-red-alert.test.sh`, `scripts/seccomp-unenforced-alert.test.sh` — exit-64 / `--help` / `--apply` rows, sourced-unchanged rows, Rule D pin rows.
- `apps/web-platform/infra/infra-config-repush-mutation.test.sh` (`:691` copies the alert suite as its unmutated control) — follow the `--apply` invocation.
- `plugins/soleur/hooks/hooks.json` — register the guard on `^Bash$`.
- Hook-registry parity sites, each with a row mirroring `destructive-command-guard.sh`'s (Kieran 2):
  `apps/web-platform/test/plugin-pretooluse-hooks-web-parity.test.ts:50` (hosted: no-op, like ADR-277
  D8 — hosted review seats have no operator `gh`/`doppler` login to protect), `apps/web-platform/server/agent-env.ts:110`
  (kill-switch override set for hosted sessions), `.claude/hooks/devin-dispositions.tsv` (`skip`, same
  reason as `:183`), `.claude/hooks/opencode-dispositions.tsv` (`bind` or `skip` per the file's rule
  for a scoped hook), `plugins/soleur/hooks/antigravity-hooks.json`, `scripts/suite-shard-legs.tsv`,
  `scripts/lib/test-affected-paths.sh`. Work runs each parity test red-first to find any site this list missed.
- `plugins/soleur/agents/engineering/review/test-design-reviewer.md` (:107) and `observability-coverage-reviewer.md` (:49-51) — read the PR body / query output from the brief; when the brief does not carry it, say "not provided" in the report and work from the diff (no `gh`, no retry loop). `deployment-verification-agent.md` stays as is (CTO F2): it emits query text for the operator and a scheduled workflow, it does not run it (read `:108-110`; Kieran 8 not applied).
- `plugins/soleur/skills/review/SKILL.md` — one line in the seat-brief sharp edges: every seat Bash call starts with the prefix; sandbox work is ONE call (`cd "$SBX" && …` / `git -C "$SBX" …`); never execute a path read from a file or variable; pass the PR body and any query output in the brief. The file is at 475919 of a 475921-byte ceiling (`plugins/soleur/test/skill-body-budget.json`), so the same commit trims redundant prose so the file ends at least 50 bytes UNDER the ceiling; `python3 scripts/lint-skill-body-budget.py` must pass. Without this line every seat loses its first call to RS-PREFIX (Kieran 7, simplicity 3).
- Deny reasons carry the instruction too: RS-PREFIX quotes the prefix; RS-CD says "your shell does not keep `cd`; use ONE call `cd "$SBX" && …` or `git -C "$SBX" …`"; RS-SHELL says "never execute a path read from a file or variable".
- `knowledge-base/engineering/architecture/decisions/ADR-157-a-hook-that-cannot-parse-its-input-asks.md` — scoped-exception note pointing to ADR-339.
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4` — `reviewSeatGuard` component + `engine.hooks -> reviewSeatGuard` edge + view includes.

## Files to Create

- `plugins/soleur/hooks/review-seat-guard.sh`
- `plugins/soleur/test/review-seat-guard-hook.test.sh` (auto-discovered by `scripts/test-all.sh` via the plugin test glob; confirm)
- `plugins/soleur/test/review-seat-guard-probe.sh` (the discoverability probe: feeds the captured real envelope, with the incident command substituted, to the hook and prints its `permissionDecision`; exists because Check 10 rejects `|`, `$` and whole test suites as the command, so DHH 7 is not applied)
- `plugins/soleur/test/fixtures/review-seat-envelope.json` (sanitized capture: `hook_event_name`, `tool_name`, `agent_type`, `agent_id` shape, `tool_input.command` only)

- `scripts/sync-ci-ssh-access-token-gate.test.sh` or a row set in an existing suite (decide at work; prefer a small new suite next to the script under `apps/web-platform/infra/scripts/`)
- `scripts/rule-audit-gate.test.sh` (exit-64 / `--dry-run` / `--help` rows)
- `knowledge-base/engineering/architecture/decisions/ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix.md` (ordinal provisional)
- `knowledge-base/engineering/operations/post-mortems/2026-12-02-review-seat-ran-baseline-data-file-postmortem.md` (via `soleur:incident`)

## Implementation Phases

1. **RED (write paths).** Add failing rows: each of the five scripts with no args exits 64, prints
   usage on stderr, and invokes no stubbed `gh`/`doppler`/`terraform` (stub log empty); `--help`
   exits 0; an unknown arg exits 64; `--apply` reaches the write path against stubs; the sourced
   alert function still files/comments against stubs exactly as before. Run; confirm red for the
   right reason.
2. **GREEN (write paths).** Implement the gates, xtrace refusals and Rule D pins; update the two
   callers; shrink both baselines. Run the five suites, `test-jaccard-duplicates.sh`, and
   `python3 scripts/lint-shell-trace-credential-refusal.py` repo-wide plus `--changed --base origin/main`.
3. **RED (guard).** Step 0: capture a real PreToolUse envelope from a review seat. Run a headless
   `claude -p` child with `--settings` adding a PreToolUse `^Bash$` hook that writes stdin to the
   scratchpad, and have it spawn one `soleur:engineering:review:*` agent that runs `true`; save the
   sanitized envelope as the fixture and set the scope regex from its `agent_type`. If the field is
   absent or unprefixed, stop and re-plan the scope key before writing any rule. Then write the
   Guard Contract matrix rows as tests (below) on that fixture, including the verbatim incident command.
4. **GREEN (guard).** Implement `review-seat-guard.sh` on `shell-argv.pl`; register in `hooks.json`
   and the parity sites. Verify the hook's output JSON shape against `destructive-command-guard.sh`'s.
5. **Docs.** Agent-definition amendments, the review SKILL.md line within its byte budget, ADR-339,
   ADR-157 note, C4.
6. **PIR.** Run `soleur:incident` inline; no production write.

## Guard Contract

### Guard 1 — review-seat guard

**Property.** No Bash call made by a `soleur:engineering:review:*` seat runs with a usable GitHub or
Doppler login, reaches the network through a named client, executes a shell on a non-literal,
non-`.sh` or stdin operand, or consists only of `cd`.

**Assembly.** One chokepoint: every seat Bash call passes the PreToolUse `^Bash$` hook chain; the
guard decides on (a) the raw command's leading bytes (RS-PREFIX) and (b) every simple command
`shell-argv.pl` emits for the remainder, including those inside `$(…)`, backticks, `bash -c`,
`eval`, and every list operator (RS-NET/SHELL/CD). Scope is the `agent_type` field only, keyed on
the captured real envelope.

**Mutation matrix.**

| # | Mutation (to the guard) | Must turn red |
|---|---|---|
| M1 | Dispatch: `agent_type` regex check inverted or removed | the out-of-scope row (main session, no `agent_type`) and the in-scope incident row |
| M2 | Prefix compare made a substring/contains test | row: prefix placed AFTER `echo x;` |
| M3 | RS-NET checks only argv0 of the FIRST record | row: `PREFIX true && gh pr view 1` |
| M4 | RS-SHELL ignores the `x` flag on a shell operand | incident row `PREFIX L=$(ls x); bash "$L"` |
| M5 | Wrapper list drops `timeout` | row: `PREFIX timeout 120 bash "$L"` (the incident spelling) |
| M6 | Wrapper list drops `rtk` | row: `PREFIX rtk curl https://example.invalid`, and the parity row |
| M9 | RS-SHELL ignores the `x` flag on argv0 | rows: `PREFIX L=$(ls x); "$L"` and `PREFIX while read f; do "$f"; done < list` |
| M10 | Prefix match requires a trailing space | must-PASS row: prefix followed by a newline then `git log -1` |
| M11 | `-c` check applied to every argv0 | must-PASS rows: `sort \| uniq -c`, `grep -c x f`, `wc -c f`, `head -c 9 f`, `git -c core.quotepath=off diff`; deny row `bash -ec 'x'` |
| M12 | `--` tail retried as a command | must-PASS rows: `git diff origin/main -- "$f"`, `grep -rn -- curl scripts/` |
| M13 | `{}` placeholder not denied | rows: `find t -name '*.test.sh' -exec {} \;`, `ls t \| xargs -I{} {}` |
| M14 | Interpreter operand `x` ignored | row: `python3 "$f"`; must-PASS `python3 scripts/x.py`, `node -e 1` |
| M15 | Unquoted glob allowed | row: `bash plugins/soleur/test/*.test.sh` |
| M16 | RS-REASSIGN removed | row: `GH_CONFIG_DIR=~/.config/gh bash x.test.sh`; must-PASS `SBX=$(mktemp -d) && git -C "$SBX" init` |
| M17 | git global-option skip removed | row: `git --no-pager fetch` |
| M7 | RS-PARSE returns allow | row: unbalanced quote after the prefix |
| M8 | RS-CD removed | row: `PREFIX cd "$SBX"` |

**Harness rows.** RED-on-harness: replace the hook path the suite invokes with `exit 0` → every
in-scope deny row reds (suite asserts `"permissionDecision":"deny"` and the rule id, not exit 0).
Must-PASS, non-canonical: `PREFIX cd "$SBX" && git -C "$SBX" log --oneline -1`,
`PREFIX bash scripts/foo.test.sh`, `PREFIX grep -rn x scripts | head` (grep-rewrite compatibility),
an `agent_type` of `soleur:engineering:research:git-history-analyzer` running `gh api …` (out of
scope at plan time; brought into scope in review round 1, so that row is now a deny).
Floor: the suite counts its in-scope deny rows and fails if the count is below the number of deny
rows in this matrix plus the Test Scenarios deny rows (set at RED; printed and pinned in the suite).

**Anchor.** The prefix constant and the deny rows live in one PR; the ADR-339 record and the C4
component are reviewed alongside, and the incident row is the verbatim transcript command.

### Guard 2 — write-path gates

**Property.** None of the five scripts performs a write unless its argv contains the write flag.

**Assembly.** Each script's direct-exec entry (the `BASH_SOURCE == $0` block or top-level flow) is
the single chokepoint; the sourced function bodies of the two alert scripts are outside it by design.

**Mutation matrix.**

| # | Mutation | Must turn red |
|---|---|---|
| W1 | Gate accepts empty argv | the no-arg row of that script (stub log non-empty or rc != 64) |
| W2 | Gate checks `$#` only (any arg writes) | unknown-arg row |
| W3 | Gate moved inside the alert function | sourced-unchanged row |
| W4 | rule-audit `--dry-run` falls through to write | dry-run row with `GH_TOKEN` set asserts no `gh issue` call |

**Harness rows.** RED-on-harness: a stub that never logs → no-arg rows must still assert rc=64, so a
silent stub cannot satisfy them. Must-PASS: `--apply` against stubs produces the expected stub calls.

## Observability

```yaml
liveness_signal:
  what: review-seat guard suite and write-gate suites pass in test-all
  cadence: every PR (CI test-all affected run)
  alert_target: CI required check on the PR
  configured_in: scripts/test-all.sh plugin/hooks test globs
error_reporting:
  destination: the deny reason returned to the seat, quoted in the seat's report to the review lead
  fail_loud: true
failure_modes:
  - mode: guard not registered
    detection: review-seat-guard-hook.test.sh registration row reads plugins/soleur/hooks/hooks.json
    alert_route: CI red on the PR
  - mode: kill switch set in an operator shell
    detection: none by design (an env var no CI job sees); documented in ADR-339 as the operator's own off switch
    alert_route: n/a
  - mode: a script's write path reachable with no args
    detection: per-script no-arg rows (stub log empty, rc 64)
    alert_route: CI red on the PR
  - mode: seat blocked by a false deny
    detection: deny reason names the rule id; review lead sees it in the seat report
    alert_route: review lead fixes the brief or files a code-review issue
logs:
  where: none on the operator machine (no egress, by design, as ADR-277's guard)
  retention: n/a
discoverability_test:
  command: bash plugins/soleur/test/review-seat-guard-probe.sh
  expected_output: "deny"
```

## Architecture Decision (ADR/C4)

### ADR

- New ADR-339 (provisional ordinal): report-only review seats run under a required credential-strip
  prefix; deny-only guard scoped by `agent_type`; why not `updatedInput` (ADR-162 single rewriter,
  grep-rewrite's host-freeze role) and why not deny-only without the prefix (inner `gh` calls);
  scoped parse-failure deny; non-goal: adversarial seat.
- Amend ADR-157 with a scoped-exception note beside the ADR-256 one.

### C4 views

- `model.c4`: add `reviewSeatGuard` component under `platform.plugin` beside `destructiveGuard`
  (`:338`), and the edge `platform.engine.hooks -> platform.plugin.reviewSeatGuard "PreToolUse deny
  for review seats; no egress"`. Checked against the model's element list: the actors and systems
  this change touches are already modelled (`plugin`, `engine.hooks`, `review` component `:268`,
  `doppler` `:494`, GitHub); no new external actor or vendor, no new data store.
- `views.c4`: include `platform.plugin.reviewSeatGuard` in the two views that include
  `destructiveGuard` (`:102`, `:133`).
- Run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and
  `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

All in this PR.

## User-Brand Impact

**If this lands broken, the user experiences:** review seats denied on every Bash call (a slow or
empty review); a customer's review agent whose tests need a toolchain cached under `HOME` (uv, mise
shims, rustup, Go, Playwright browsers) reporting "could not run"; a devcontainer, Codespaces or WSL
checkout where git refuses the repository as "dubious ownership" until the agent retries with
`git -c safe.directory="$PWD"`; a customer's review agent that cannot write git in a scratch sandbox
(their repository has no `scripts/soleur-sandbox.sh`) and compares with `diff -r`; or an alert script that no longer files its plain-language issue on a
red deploy.
**If this leaks, the user's workflow is exposed via:** a review seat that still runs a production
write (a copied secret, a stray issue comment) on the founder's own account, or on a self-hosted
customer's account through credentials the prefix does not strip (scope-out 2).
**Brand-survival threshold:** single-user incident (raised from `aggregate pattern` in review round 1,
CTO ruling F10, 2026-12-02)
**Reason:** the incident and the hosted exposure each reach one founder's account, and the stricter
default applies where user data is involved. The guard ships in the plugin, so it also runs in
customers' CLI review seats; a false deny degrades a review and exposes no data.
**Scoped out, with follow-ups:** (1) hosted sessions keep the guard off (its prefix would overwrite
the hosted `GIT_CONFIG_COUNT` hardening) while their seats hold the founder's write-capable
installation token (#13434); (2) a self-hosted customer's cloud, payment and database credentials
held outside `HOME`'s usual stores, ssh keys on disk, and keychains outside Linux stay usable in a
review seat (#13442). Both are ADR-339 residuals. Sourced alert
behaviour is pinned by its existing suites.

## Open Code-Review Overlap

1 open scope-out mentions a planned file: #8881 (`review/SKILL.md`, a test-scripts rebalance summary).
Acknowledge: different concern; this plan adds one seat-brief line and trims an equal-or-larger span.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F6 (two rounds, 2026-12-02); see Decisions. No legal, product,
marketing, finance, sales, operations or support implication: no user-facing surface, no personal
data, no vendor change.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "make no-arg write paths refuse with exit 64 in plugins/soleur/skills/operator-digest/scripts/provision-operator-digest-repo.sh, scripts/infra-config-red-alert.sh and scripts/seccomp-unenforced-alert.sh" [brief] | Write-path gates; Phases 1-2; Guard 2 | mapped |
| 2 | "restrict report-only review seats (no gh/doppler/network; never run a path taken from a data file; sandbox commands as ONE call with `cd \"$SBX\" &&` or `git -C \"$SBX\"`)" [brief] | review-seat-guard.sh; Phases 3-5; Guard 1 | mapped |
| 3 | "write the PIR for the incident" [brief] | Phase 6; post-mortem file | mapped |
| 4 | "Make the three scripts refuse to write without an explicit verb or `--apply`" [issue #13331] | Write-path gates | mapped |
| 5 | "Have review-seat briefs (or a PreToolUse hook scoped to subagents) refuse `bash <path>` when the path is not a `*.sh` file, or run report-only seats with `GH_TOKEN`/`DOPPLER_TOKEN` unset" [issue #13331] | RS-SHELL + RS-PREFIX | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| five script gates, test rows | asks 1, 4 | asked |
| sync-ci-ssh-access-token.sh, rule-audit.sh gates, rule-audit.yml, test-jaccard-duplicates.sh | — | inferred — justification: same class as ask 4 found by the census; a known no-arg prod write left open (CTO F5) |
| xtrace refusals, Rule D pins, baseline shrink | — | inferred — justification: the `--changed` lint (`ci.yml:611`, an advisory job per #13346) flags any edited baselined script without them, and the repo-wide run must stay green once the baseline entries go; remediating beats re-baselining |
| review-seat-guard.sh, hooks.json, test suite | asks 2, 5 | asked |
| agent-definition amendments | ask 2 ("no gh/doppler") | asked |
| RS-CD rule and its deny-reason text; review SKILL.md seat-brief line | ask 2 ("sandbox commands as ONE call") | asked |
| shared wrapper table move; hook-registry parity rows | — | inferred — justification: a second unwrap table drifts (rtk gap found at review); the parity tests fail any unlisted hook |
| envelope capture fixture | — | inferred — justification: the scope key must be measured on the real host, not the docs |
| review-seat-guard-probe.sh | — | inferred — justification: preflight Check 10 rejects a discoverability command containing `\|` or `$` |
| ADR-339, ADR-157 note, C4 | — | inferred — justification: wg-architecture-decision-is-a-plan-deliverable (new trust boundary) |
| PIR | ask 3 | asked |

### Split Assessment

- Subsystems touched: 5 — plugins/soleur, scripts, apps/web-platform, .github, knowledge-base
- Planned files: ~26 | Estimated changed lines: ~700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — justification: one incident, one class; the two halves are each other's
  defence (the guard alone leaves literal `.sh` writes; the gates alone leave inner `gh` calls), and
  knowledge-base/.github edits are a doc and a one-line caller change.

## Acceptance Criteria

- AC1. For each of the five scripts: no args → rc 64, usage on stderr, zero stubbed `gh`/`doppler`/
  `terraform` invocations; unknown arg → rc 64; `--help` → rc 0; write form reaches stubs as before.
- AC2. Sourced `infra_config_red_alert` / `seccomp_unenforced_alert` behaviour unchanged: every
  pre-existing row in their suites passes unmodified.
- AC3. `python3 scripts/lint-shell-trace-credential-refusal.py` (repo-wide) and `--changed --base
  origin/main` exit 0; the five entries are gone from `baseline.txt`, the two from `-d.baseline.txt`.
- AC4. The guard denies the verbatim incident command from a `soleur:engineering:review:*` seat with
  rule RS-SHELL (with the prefix) or RS-PREFIX (without), and every Guard 1 matrix row reds its target.
- AC5. The guard emits nothing for a call without `agent_type` and for a non-review `agent_type`.
- AC6. Under the prefix, deterministic and network-free: `gh auth status` → rc != 0 (real binary,
  skipped with a printed reason when `gh` is absent); `git config --global --get credential.helper`
  prints nothing; `git ls-remote git@127.0.0.1:x/y` → rc 128 with "Could not read from remote
  repository" (`GIT_SSH_COMMAND=false` runs `false`; measured 2026-12-02, no ssh started). The
  `ssh://host:port` form is unusable here: git refuses a port for the `simple` ssh variant. The repo's
  `.git/config` helper (`password=$(gh auth token)`) yields an empty password under the prefix.
- AC6b. Under the prefix: `doppler me` → rc != 0 (skipped with a printed reason when `doppler` is
  absent); with `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=store` set
  BEFORE the prefix, `git config --get credential.helper` after it prints nothing; `BASH_ENV` is empty.
- AC10. The review-seat guard's scope regex matches the `agent_type` in the captured real envelope
  fixture, and the probe run on that fixture prints `deny`.
- AC11. Every hook-registry parity test listed in Files to Edit passes; the wrapper-list parity row
  passes and reds when a name is removed from the seat guard's list.
- AC12. `python3 scripts/lint-skill-body-budget.py --base origin/main` passes with review `SKILL.md` at least 50 bytes
  under its ceiling.
- AC7. `rule-audit.yml` passes `--apply`; `test-jaccard-duplicates.sh` passes with `--dry-run`.
- AC8. ADR-339 and the ADR-157 note exist; C4 tests and `c4-count-parity.test.sh` pass.
- AC9. PIR file exists under `knowledge-base/engineering/operations/post-mortems/`.

**Status at cf52e86ba3 (QA, 2026-12-03):** AC1, AC4, AC5 and AC10 are re-probed directly (hook decisions; the five scripts refuse with 64, `--help` 0, zero stub calls). AC2, AC3, AC6, AC6b, AC7, AC8, AC11 and AC12 are asserted by the CI suites and lints at that head. AC9 is not met: the operator skipped the PIR (2026-12-02).

## Test Scenarios

- Incident replay: envelope with `agent_type` security-sentinel and the transcript command → deny.
- Prefix present + `cd "$SBX" && git init` → deny RS-WRITE (superseded in review round 2: the sandbox `git` verb is a
  seat's only git-write path, so `cd "$(git rev-parse --show-toplevel)" && bash scripts/soleur-sandbox.sh git "<path>" -- init -q`
  → allow); prefix + lone `cd "$SBX"` → deny RS-CD.
- Prefix + `bash scripts/x.baseline.txt` → deny RS-SHELL; prefix + `bash scripts/x.test.sh` → allow.
- Prefix + `cat list | xargs -n1 bash` → deny RS-SHELL; prefix + `curl https://x` → deny RS-NET.
- Each script: no-arg / unknown / `--help` / write-form rows against stubs.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- `scripts/test-jaccard-duplicates.sh` wraps rule-audit in `|| true`; its output assertions are what
  turn it red after the gate, so update the call in the same commit.
- The alert scripts are sourced under `set -uo pipefail`; an `exit` at top level kills the workflow
  step. The xtrace arm must `return` first.
- ADR-339 is a provisional ordinal (free on every pushed branch at plan time, 2026-12-02); re-check at ship.
- The baseline drawdown (both `.baseline.txt` files) lands in the SAME commit as the five script
  remediations: the lint compares the baseline to the live census.
- The natural repair for an exit 64 is adding `--apply`. In a seat that retry still runs under the
  prefix, so `gh`/`doppler` fail unauthenticated; in the main session `--apply` is the operator's
  normal authority. Test both.
- `perl` and `jq` are hook dependencies (as for ADR-277's guard); either missing inside a matched
  seat is RS-PARSE deny, outside a seat the hook exits 0 before needing them.
