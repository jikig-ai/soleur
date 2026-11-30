---
title: "fix: grep-rewrite hook keeps a caller's --include effective"
type: fix
date: 2026-11-30
slug: fix-grep-rewrite-hook-include-noop
branch: feat-one-shot-13172-grep-hook-include
issue: 13172
closes: 13172
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix: grep-rewrite hook keeps a caller's --include effective

## Enhancement Summary

**Deepened on:** 2026-11-30, at a size matching a one-hook fix.
**Agents:** CTO (ruling), learnings-researcher, kieran-rails-reviewer, code-simplicity-reviewer,
security-sentinel. The full skill and agent fan-out and the registry overlap check were not run.

1. The first draft's scan mishandled attached option values; the CTO's arms fix that.
2. Two mutation rows as first written did not redden. They now name inputs that do, re-run on the prototype.
3. Security fuzz found no new `.env` exposure on current grep; GNU grep 2.12 is the recorded exception.

## Overview

The `grep` function that `.claude/hooks/grep-rewrite.sh` prepends to Bash commands passes
`--exclude=.env` before the caller's arguments. GNU grep decides what happens to a file matching no
pattern from the FIRST `--include`/`--exclude` option, so the injected exclude silently turns a
caller's `--include=GLOB` into a no-op. The fix injects `--include=.env --exclude=.env` instead of
`--exclude=.env` when the caller's first filter option is an `--include`. `"$@"` is never edited.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

Measured on this host 2026-11-30 (GNU grep 3.12, bash 5.3.20, dash) with `command grep`:

| argv | listed (tree: a.md, b.sh, .env, sub/.env, sub/c.sh) |
|---|---|
| `-rl --exclude=.env --include='*.sh' x .` (today) | a.md, b.sh, sub/c.sh |
| `-rl --include='*.sh' --exclude=.env x .` | b.sh, sub/c.sh |
| `-rl --include=.env --exclude=.env --include='*.sh' x .` (the fix) | b.sh, sub/c.sh |
| `-rl -- x . --exclude=.env` (trailing exclude after `--`) | .env surfaces, rc=2 |

- `--exclude-dir` does not count as the first filter option. `--inc` abbreviates `--include`; the split
  form `--include GLOB` works.
- Review: a 24,000-argv fuzz over 20 shell states (GNU grep 3.12, bash 5.3) found no argv where the new
  function lists `.env` and the current one does not.
- Why the pair is safe: the first option being an include makes unmatched files excluded. `.env`
  matches both injected options and the last match wins, so it stays excluded unless the caller's own
  glob matches it, which is the already recorded LIMIT 1 (unchanged).
- Prototype differential over 34 argv shapes, bash, `bash --posix` and dash identical: every result is
  native grep minus `.env`, apart from LIMIT 1 shapes (unchanged) and the residues in Design. Checked
  on the first draft of the same single-pass scan: `set -euo pipefail`, `IFS='.='`, `nullglob`,
  5,000 operands (0.13 s).
- CTO fuzz against native minus `.env`: first draft 5,000 argvs gave 89 differences; the final form,
  8,000 argvs, 58. The 4 `.env` hits were all LIMIT 1; the 24 shortest samples read all involved
  `--label` or `--exclude-dir`.
- Baseline suite: 71 passed, floor `MIN_ASSERTIONS=60`. AC1a pins the prefix byte-exact
  (`EXPECTED_PREFIX`); the AC7 control pins the injected argv of a call without `--include`.
- Learnings applied: mutate-probe every new row
  (`2026-11-07-a-pin-whose-harness-runs-only-arg-two-passes-vacuously.md`); CI's bash is older than
  the host's (`2026-10-08-a-pipe-tail-swapped-for-a-command-substitution-aborts-mute-and-the-green-suite-ran-on-a-newer-toolchain-than-ci.md`),
  so the prefix stays POSIX plus `local`, as today.
- No learning covers GNU `--include` semantics. zsh is not installed here, so zsh is not measured; the
  new text uses only constructs the prefix already uses plus `${v:+"w"}`.

**Premise Validation.** #13172 is OPEN with no closing PR; the only PR naming it, #13186, is this
branch's own draft. The bug reproduces on this branch. ADR-162 divergence 4 records `--include` wins
for a file matching both patterns and rejects appending after `"$@"`; it does not cover this case.

**Property List.** (1) A caller's `--include` restricts the file set. (2) `.env` stays excluded
wherever it is today. (3) A caller's `--` and operands behave as in native grep. (4) A call without
`--include` gets today's argv.

**Cut List.** Post-filtering output (breaks `-l/-c/-o/-q` and exit codes); rebuilding argv (arrays are
a dash syntax error, the `set --` rotation took 47 s at 5,000 operands); dropping the exclude when an
`--include` appears (a misread loses the guard).

## User-Brand Impact

- **If this lands broken, the user experiences:** a Bash `grep` in an agent session that returns too
  many or too few files, with nothing printed about it.
- **If this leaks, the user's data is exposed via:** a recursive grep printing `.env` contents into the
  agent transcript.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** the hook is repo development tooling, not shipped to users,
  and the `.env` exclude stays an injected option on every path that has it today.
- threshold: none, reason: the touched paths are development hooks and the secret exclusion is not narrowed.

## Files to Edit

- `.claude/hooks/grep-rewrite.sh`: `SGR_PREFIX` and the comment above it
- `.claude/hooks/grep-rewrite.test.sh`: `EXPECTED_PREFIX`, new rows, `MIN_ASSERTIONS`
- `.claude/hooks/lib/hook-input.sh`: one comment cites "grep-rewrite.sh line 197"; replace with "the
  tool_name gate in grep-rewrite.sh" (the comment sits inside a jq program: no apostrophe, no dollar sign)
- `knowledge-base/engineering/architecture/decisions/ADR-162-pretooluse-hooks-may-rewrite-tool-input.md`: dated amendment

## Files to Create

None.

## Open Code-Review Overlap

None.

## Observability

```yaml
liveness_signal:
  what: the emitted updatedInput envelope carries the new prefix
  cadence: every Bash call containing grep
  alert_target: hooks suite failure in CI
  configured_in: .claude/hooks/grep-rewrite.test.sh
error_reporting:
  destination: .claude/.rule-incidents.jsonl rows grep-rewrite-disarm and hook-input-* (unchanged)
  fail_loud: suite rows go red in CI
failure_modes:
  - mode: caller --include ignored again
    detection: the two-file row in grep-rewrite.test.sh
    alert_route: required CI check on the PR
  - mode: .env surfaced by a recursive grep
    detection: existing .env row plus the new .env rows
    alert_route: required CI check on the PR
logs:
  where: .claude/.rule-incidents.jsonl
  retention: rotated by the weekly aggregator
discoverability_test:
  command: git grep -h -o -F -e '"--include=.env"' -- .claude/hooks/grep-rewrite.sh
  expected_output: "--include=.env"
```

## Design (CTO ruling, 2026-11-30)

Replace `SGR_PREFIX` with this one-line function (742 bytes against 468 today):

```bash
grep(){ local _soleur_grep_rw _sgr_s= _sgr_i=; for _soleur_grep_rw in "$@"; do case "$_soleur_grep_rw" in -*-filter*|-*-pager*|-*-view*|-*-format-open*|-*-config*|---*|-@*|-*-save-config*|-[Zz]*|-[!-]*[Zz]*|--null|--null-data) command grep "$@"; return;; esac; case "$_sgr_s:$_soleur_grep_rw" in e:*) _sgr_s=;; :--|:--exclude|:--exclude=*|:--exclude-f*) _sgr_s=d;; :--inc*) _sgr_s=d _sgr_i=1;; :--reg*=*) ;; :--reg*) _sgr_s=e;; :--*) ;; :-*[efmABCdDX]?*) ;; :-*[efmABCdDX]) _sgr_s=e;; esac; done; command grep -I --exclude-dir=.git --exclude-dir=.svn --exclude-dir=.hg --exclude-dir=.bzr --exclude-dir=.jj --exclude-dir=.sl --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=.next ${_sgr_i:+"--include=.env"} --exclude=.env "$@"; };
```

(In the hook it keeps the trailing space after `};`.) State `_sgr_s`: `e` means the next argument is an
option value, `d` means decided (a `--`, an exclude first, or an include first). The 12 bypass arms are
untouched, so the bypass argv is unchanged. `"--include=.env"` is quoted inside the expansion so a
caller's `IFS` cannot split it.

Comment changes in the hook: state the first-option rule and the pair, keep limits 1 to 4, and list the
residues.

Accepted residues, `.env` guard intact in each except 5:

1. `--exclude-from` with an empty file before `--include`: today's over-report remains.
2. A separate `--label`, `--exclude-dir` or `--group-separator` value that itself looks like a filter
   option or is `--`: wrong detection, can under-report or over-report silently.
3. `POSIXLY_CORRECT` with `--include` after an operand: grep prints an error for the operand, nothing
   is listed.
4. A caller that has made `_sgr_s` or `_sgr_i` readonly, or uses `set -k`, `localvar_inherit` or its own
   `local`: the call can fail or under-report, and no `.env` content appears. The security reviewer
   measured these.
5. GNU grep 2.12 (2012) alone surfaces `.env` with the pair. 2.5.4, 2.6.3, 2.9, 2.10, 2.14, 2.20, 2.21,
   3.8, 3.11 and 3.12 do not; 2.11, 2.13 and 2.25 to 3.7 are unmeasured, as are zsh and BSD grep.

> **Superseded 2026-11-30 (review of #13186):** the shipped function is 747 bytes. `:--*=*` replaces
> `:--reg*=*`, the separate-value arm now also covers `--file`, `--la*`, `--exclude-d*` and `--g*` (so
> residue 2 is gone), the short-option class is `[ef]`, and `_sgr_s=d` is not set on an include.
> Residues added by review: `nocasematch`, a blank-lines-only `--exclude-from` file, and the `-q` read.
> The current list is ADR-162 "Amendment 2026-11-30".

## Guard Contract

### Guard 1 — .env exclusion with caller filters

**Property.** On every non-bypass call the injected options exclude `.env` unless the caller's own
`--include` matches it, and, outside the injected `--exclude-dir` set and the listed residues, the
searched files are those native grep would search for the same arguments.

**Assembly.** The single `command grep` at the end of the `grep()` body is the one chokepoint for every
non-bypass call; the injected options and `"$@"` meet only there. The bypass arms are a separate,
unchanged exit.

**Mutation matrix.** Rows 1 to 10 were run against the final prototype function and each reddened the row
named, except that row 4 used the exclude-first and `-e` rows and the AC7 control was not part of the
prototype rows. Row 11 is the existing floor, not re-run. Re-run all of them in Phase 3.

| # | Mutation | Row that reddens |
|---|---|---|
| 1 | drop the injected `--include=.env` | two-file `--include` row |
| 2 | move `--include=.env` after `--exclude=.env` | two-file row, `.env` operand row |
| 3 | drop `--exclude=.env` | existing `.env` row |
| 4 | always inject `--include=.env` | exclude-first rows, AC7 control |
| 5 | drop the `--` stop | `-- --include=foo` row |
| 6 | drop the exclude-first stops (all, or one spelling) | exclude-first rows |
| 7 | accept only `--include=` | split `--include GLOB` row |
| 8 | drop the value-taking short arm, or never reset state `e` | `-e --include=foo`, `-e x -e --` rows |
| 9 | drop the attached-value arm or the `--reg*=*` arm | `-fpfile` (FILE ends in `e`), `--regexp=x` rows |
| 10 | drop the long-option no-op arm | `--ignore --include` row (no full-length option reddens it) |
| 11 | suite: neuter `want` to a no-op | `MIN_ASSERTIONS` floor |

Must-pass, non-canonical: `--include='*.sh' -- x .` and `--recursive --include='*.sh'` (passes with or
without the arm in row 10).

**Anchor.** AC1a's literal prefix is edited in the same diff as the hook, so it proves consistency only;
the behavioural rows run real GNU grep, which the diff cannot edit.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-162 with a short dated section (the dated text above it is unchanged): divergence 4's
"last match wins" omits the default for a file matching nothing, which comes from the first option;
record the pair, the residues and the new prefix size.

### C4 views

No C4 impact. The change alters options inside an already modelled hook: no actor, external system,
store or access edge changes, and the hook's description in `model.c4` (guards tool calls, untrusted
envelope) stays true. Confirm with `bash plugins/soleur/test/c4-count-parity.test.sh`.

## Implementation Phases

### Phase 1: RED

In `grep-rewrite.test.sh`, next to the `.env` block, add rows that run the extracted `PREFIX` against
real grep in a fresh directory, comparing sorted `-l` output. Keep every existing row.

1. Two files `a.md`, `b.sh` with `x`: `grep -rl --include='*.sh' x .` lists exactly `./b.sh`. Control:
   the same tree under `command grep -rl x .` lists two.
2. Split `--include '*.sh'`; trailing `--include`; `--include='*.sh' -- x .`; `--recursive --include`.
3. A caller's `--`: `-- --include=foo .` over files containing that literal lists all but `.env`.
4. `-e`, `-rle`, `--regexp`, `--reg` followed by `--include=foo` as pattern; `-e x -e -- --include='*.sh'`;
   `--regexp=x --include`; `-fpfile --include` and `-fpfile -- --include=foo`
   (the FILE name must end in `e`); `--ignore --include='*.sh'`; `-ex --exclude='*.md' --include='*.sh'`.
5. Exclude first (`--exclude=`, `--exclude GLOB`, `--exclude-from=`) with a third file `c.txt`: `c.txt`
   stays listed and `.env` does not.
6. `.env` absent with `--include='*.sh'`, and `grep -l --include='*.sh' x .env` prints nothing.
7. Fake-grep argv row: `--include` gives `[--include=.env] [--exclude=.env]` then the caller's
   arguments unchanged.

Do not pipe the output of a command the suite stubs into `grep` or `jq` (`grep-q-pipe-guard.test.sh`
carries rows for this suite). Run: the new rows that pin the fix fail, existing rows pass.

### Phase 2: GREEN

Change `SGR_PREFIX`, its comment, `EXPECTED_PREFIX`; raise `MIN_ASSERTIONS` to a floor below the new
total and above 71. The AC7 control stays byte-identical.

### Phase 3: ADR and verification

ADR-162 amendment, then the mutation matrix on a scratch copy of the hook and the Acceptance Criteria.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled the design; rulings are in
`knowledge-base/project/specs/feat-one-shot-13172-grep-hook-include/decision-challenges.md`. No UI,
regulated-data or infrastructure surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the grep wrapper hook silently ignores --include" | Phase 2 | mapped |
| 2 | "Keep the .env secret-exclusion guard intact" | Phase 1 items 5 and 6, Guard 1 | mapped |
| 3 | "keep a caller's `--` working" | Phase 1 items 2 and 3 | mapped |
| 4 | "add a row to grep-rewrite.test.sh (two files, --include for one, exactly one listed)" | Phase 1 item 1 | mapped |
| 5 | "keeping the existing .env row" | Phase 1 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.claude/hooks/grep-rewrite.sh` | "the grep wrapper hook silently ignores --include" | asked |
| `.claude/hooks/grep-rewrite.test.sh` | "add a row to grep-rewrite.test.sh" | asked |
| state machine for option values and `--` | "keep a caller's `--` working" | asked |
| `.claude/hooks/lib/hook-input.sh` comment | — | inferred — justification: the hook comment growth moves line 197, and `cq-cite-content-anchor-not-line-number` requires a content anchor |
| ADR-162 amendment | — | inferred — justification: ADR-162 divergence 4 states the include/exclude rule this fix corrects, and a stale record would mislead the next editor |

### Split Assessment

- Subsystems touched: 2 — `.claude`, `knowledge-base`
- Planned files: 4 | Estimated changed lines: 150
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] `bash .claude/hooks/grep-rewrite.test.sh` reports 0 failed, with the two-file row present.
- [x] The existing `.env is NOT surfaced by a recursive grep`, LIMIT 1, 2 and 4 rows and the AC7 control are unedited.
- [x] Every Guard 1 mutation reddens at least one row (run on a scratch copy).
- [x] The emitted function runs in bash, `bash --posix` and dash with the same output.
- [ ] `hook-input-contract`, `hook-tool-kind`, `plugins/soleur/test/hook-input-classification-mutation.test.sh`, `hookeventname-coverage`, `grep-q-pipe-guard`, `incident-sandbox-coverage` suites pass on the PR head in CI
      (locally, `incident-sandbox-coverage` and `hook-input-contract` read a ledger that concurrent sessions append to).
- [x] ADR-162 has the dated amendment; `scripts/check-adr-ordinals.sh` passes.
- [x] PR body carries `Closes #13172`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- Agent Bash calls run through the currently installed hook; use `command grep` while verifying.
- CI runs an older bash and GNU grep than this host; the suite result in CI is the one that counts.

<!-- no-test-scenarios: hook-only change with no browser or API surface; the suite grep-rewrite.test.sh is the QA. -->
