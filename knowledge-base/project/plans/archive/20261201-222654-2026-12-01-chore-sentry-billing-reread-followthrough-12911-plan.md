---
title: "chore(followthrough): enroll the 2026-12-16 Sentry billing re-read on #12911 in the sweeper"
date: 2026-12-01
slug: chore-sentry-billing-reread-followthrough-12911
branch: feat-one-shot-12911-billing-reread-followthrough
issue: 12911
closes: ""
type: chore
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-01 (after plan review the same day)
**Sections enhanced:** Verdict table, number handling, exit-5 messages, credential and transport,
Technical Considerations, Observability, Phase 4, Test Scenarios
**Agents used:** soleur:engineering:review:security-sentinel (with the verify-the-negative pass),
soleur:engineering:review:test-design-reviewer (B, 7.6/10; pyramid PASS, unit),
soleur:engineering:review:observability-coverage-reviewer; live checks run in-session (jq 1.8.2
float printing, today's derived figure, the anchored ledger regex on `origin/main`, cited workflow
and sweeper lines). Halt gates 4.6, 4.7, 4.8, 4.11 and 4.12 pass; 4.9, 4.10 and 4.13 do not trigger.

### Key Improvements

1. jq errors no longer reach the public comment: every jq call sends stderr to `/dev/null`, since
   jq quotes the offending string in its error and the sweeper posts stderr; the canary check now
   reads stdout and stderr.
2. V3 is tighter: any curl rc != 0 fails even when `-w` printed `200` (rc 63, size cap), and the
   body must be exactly one JSON object (`{}{}` fails); `LC_ALL=C` pins the regexes and the date
   compare.
3. The suite asserts cause lines on exit-3 rows (3 is the default, so an exit code alone proves
   nothing), uses a strict-argv curl fake, and adds T29-T36.
4. Observability cites layer 6 per mode and lists the Guard 3, timeout, xtrace and silent
   un-enrollment modes; the two uncovered sweeper gaps point at #6470 and #8349; the discoverability
   literal is `period_start=20`, printed only after a successful read.
5. Local-run recipe hardened (`prd_terraform`, `env -u SHELLOPTS -u BASH_ENV bash --norc`, stdout
   only) and Phase 4 gains an enrollment-liveness check for any session after 2026-12-17.

### New Considerations Discovered

- The sweeper merges probe stderr into the public comment (`scripts/sweep-followthroughs.sh:829`),
  so "print only validated tokens" must cover stderr, not just stdout.
- No sweeper heartbeat exists (#8349), so a sweeper that stops running is invisible to this probe
  as to every other tracker.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Tracker #12911 keeps two items open after #12844 cut Sentry uptime monitors from 5 to 1: the
billed uptime usage on the first billing period after 2026-12-16, and the Sentry Team row of the
expense ledger moving from 54.06 to 50.06. Both depend on a date, so nobody should have to remember
them. This plan adds one follow-through probe that the daily sweeper runs from 2026-12-17 and that
shuts the tracker only when both hold.

## Research Insights

### Premise Validation

- **#12911 is OPEN** (`gh issue view 12911`), labels `priority/p2-medium,type/chore,domain/engineering`,
  no `follow-through` label and no `soleur:followthrough` directive in the body. Its two unticked
  boxes are AC4's billing read and the ledger re-read after 2026-12-16. The 2026-12-01T10:27:24Z
  comment records `.categories.uptime.usage` = **5** ("informational because this billing period
  includes the time before the delete"); the 17:42:48Z comment restates both open items.
- **Collision pre-check:** `collision-precheck.sh 12911` reported PR #13297. It is this branch's own
  draft PR (`headRefName` = `feat-one-shot-12911-billing-reread-followthrough`, no files), so it is
  not a duplicate.
- **#4296** (60-day observability re-decision) is unrelated, as the brief says. **#12386** is OPEN and
  matters: it arms 4 more Sentry cron monitors, after which the honest ledger figure is 53.18, not
  50.06 (the ledger row's own projection). Handled by ruling D7 below.
- **Billing endpoint, measured live 2026-12-01 (read-only GETs).** The ledger row's notes and
  `scripts/sentry-alert-live-fidelity.sh:132-136` (destination pins) point at
  `GET https://jikigai-eu.sentry.io/api/0/customers/jikigai-eu/` (`SENTRY_API_HOST` in Doppler
  `prd_terraform` = `jikigai-eu.sentry.io`). The response today: `billingPeriodStart` `2026-11-17`,
  `billingPeriodEnd` `2026-12-16`, `renewalDate` `2026-12-17`, `contractPeriodStart` null;
  `.categories.uptime` = `{reserved: 1.0, prepaid: 1.0, usage: 5, onDemandQuantity: 4,
  onDemandSpendUsed: 400}`; `.categories.monitorSeats` = `{reserved: 1.0, usage: 28,
  onDemandQuantity: 27, onDemandSpendUsed: 2106}`. So the first qualifying period starts
  **2026-12-17**, which matches the brief's `earliest=2026-12-17T00:00:00Z`. `reserved` is a JSON
  float (`1.0`), `usage` an integer: fixtures must keep that wire shape.
- **Token reachability, measured.** Doppler `prd_terraform` `SENTRY_IAC_AUTH_TOKEN`,
  `SENTRY_AUTH_TOKEN`, `SENTRY_API_TOKEN` and `SENTRY_ISSUE_RO_TOKEN` all return HTTP 200 with
  byte-identical bodies. `SENTRY_ISSUE_RO_TOKEN` is the `inline-read-prd` Internal Integration with
  scopes `[event:read, org:read]` (ADR-031 amendment 2026-06-17). The sweeper already binds
  `SENTRY_ACTIONS_RO_TOKEN` (`actions-read-prd`, scopes exactly `[event:read, org:read,
  project:read]`, `.github/workflows/scheduled-followthrough-sweeper.yml:139`), a superset. Its value
  is a GitHub secret and cannot be read locally, so its read of this endpoint is inferred, not
  measured; the first qualifying sweep (2026-12-17 18:00 UTC) measures it, and a 401 or 403 there
  is a named CANNOT ESTABLISH, never a pass.
- **Ledger row on origin/main**, measured: exactly one line matches
  `^| Sentry Team | Sentry | observability |` (plus a space), Amount cell `54.06`, Renewal Date `2026-12-16`. The
  Notes cell contains an escaped `\|`, so the Amount must be read by an anchored literal prefix on
  the leading cells, not by splitting the whole line on `|`.

### Property List (Phase 0.6b)

1. P1: #12911 closes without anyone remembering the date, once the billed uptime usage is 1 in a
   billing period that starts on or after 2026-12-16 **and** the ledger row reads 50.06.
2. P2: a failed or unparseable read never closes the tracker (#12911).
3. P3: the daily tracker comment says which condition is unmet, and when only the ledger is owed it
   names the exact edit.
4. P4: the credential never reaches argv, xtrace output or the public tracker comment.
5. P5: the probe's exit contract is exercised in CI, the way the sweeper runs it.

### Cut List (Phase 0.6b)

- **New GitHub secret / workflow `env:` binding** → P4 needs a credential → the existing
  `SENTRY_ACTIONS_RO_TOKEN` binding already covers it (ruling D4). Cut: no edit to
  `.github/workflows/scheduled-followthrough-sweeper.yml`.
- **Doppler read inside the probe** (the brief's "Doppler read failure" arm) → P1 at sweep time →
  the sweeper's `sweep` arm has no Doppler access and the existing secret covers it. Cut; the probe
  header documents a local-run mapping instead.
- **Separate probe or tracker for the ledger edit** → P3 → exit 5 with the exact edit on #12911
  covers it (ruling D3). Cut.
- **Asserting `reserved` / `onDemandQuantity`** → P1 → `usage == 1` with `reserved == 1` already
  implies no billed overage (ruling D8). Cut to diagnostics.

- **Cut at plan review (2026-12-01, DHH + code-simplicity, corroborated by Kieran and the CTO
  devex seat finding defects in the same mechanisms):** the in-probe `git fetch` and its
  `ledger_ref=` print (`actions/checkout` writes `refs/remotes/origin/main` at any depth for a run on
  main, and it is fresh as of the job start; `fetch-depth: 0` only adds the other branches);
  the post-merge temporary-`earliest` dry run (P2 already turns a token failure on the first
  qualifying sweep into a named CANNOT ESTABLISH; the dry run cost two body edits and carried a
  two-directive bug); the `FT12911_REPO` env seam (the suite copies the probe into a fixture repo
  instead); an in-suite harness self-test (the floor plus the non-zero rows already catch it).

### Value-proposition measurement (Phase 0.6c)

Not a cost-saving mechanism. The saving it confirms (about $4/mo of Sentry uptime) was measured by
#12844; this plan only automates the re-read.

### Relevant files

- `plugins/soleur/skills/ship/references/followthrough-stub-template.sh`: the scaffold (xtrace
  refusal prologue, exit vocabulary 0/1/2/3/5, `# soleur:followthrough-stub v1` marker, optional).
- `scripts/followthroughs/sentry-checkins-3859.sh:36-39,61-64`: `_bearer_ok` token-shape guard and
  `curl --disable --noproxy '*' --config - < <(printf 'header = "Authorization: Bearer %s"\n' ...)`.
- `scripts/followthroughs/anthropic-admin-key-6297.test.sh:280-292,342-362`: curl PATH shim that
  records argv and stdin per call and asserts the bearer is absent from argv, present as a stdin
  `header =` line, `--disable` first and `--config -` present. Copy this assertion.
- `scripts/followthroughs/cwv-field-rum-9178.test.sh:70-95`: curl stub with a fixture and a mode
  switch (200 / 401 / non-JSON) under `env -i PATH="$WORK/bin:/usr/bin:/bin"`.
- `scripts/followthroughs/git-data-reboot-evidence-landed-8210.sh:76-86` and its test `:70-101`:
  `git rev-parse --verify origin/main`; the test builds the fixture under `git_fixture_env`, copies
  the probe into the fixture repo and fakes the ref with `git update-ref refs/remotes/origin/main
  HEAD` and no remote. That probe
  closed #8210 PASS through the real sweeper, so `origin/main` resolves there.
- `scripts/sweep-followthroughs.sh`: `parse_directive()` at `:253-312` (the awk parser to re-run
  against the live body), launcher env at `:142-190` (PATH pinned to the FHS default, `HOME`,
  `SOLEUR_FT_EARLIEST`, declared names only), Guard 3 at `:760-795` (an unset or empty secret posts
  REQUIRED SECRET MISSING and reds the run), earliest gate at `:653-657`, `FT_PROBE_TIMEOUT` 300 s
  at `:66`, closed-set re-run for up to 14 days after a HUMAN close as completed (exit 1 reopens, exit 5
  comments); `closed_precheck` skips an issue that carries the sweeper's own PASS comment, so a
  sweeper PASS close is never re-run.
- `scripts/lint-followthrough-varq-ban.sh`: rule 1 (no `${VAR:?}`), rule 2 (the retired Sentry
  env-var name is banned anywhere under `scripts/followthroughs/`, comments and tests included),
  rule 3 (every repo-relative path a probe assigns must be tracked).
- `scripts/lint-shell-trace-credential-refusal.py`: rule A (xtrace refusal in the prologue), rule E
  (no `Authorization:` header or `-u` on curl argv).
- `scripts/followthrough-exec-bit.test.sh`: index mode 100755 for every `scripts/followthroughs/*.sh`,
  `.test.sh` included.
- `scripts/test-all.sh:6260-6310`: probe suites are registered by an explicit
  `run_suite "scripts/<label>" bash scripts/followthroughs/<x>.test.sh` line (they are not in
  `SUITE_GLOBS`); `plugins/soleur/test/scripts-shard-totality.test.sh` fails a label with no row
  in `scripts/suite-shard-legs.tsv`; `python3 scripts/regenerate-shard-manifest.py --incremental
  --write` adds the row to both TSVs.
- The ship-time enrollment hook under `.claude/hooks/` (its file name and regex are quoted inside
  the fenced block in Sharp Edges, because this plan's unfenced text is part of that hook's corpus):
  it fires on `gh pr ready` / `gh pr merge --auto`.
- `.claude/hooks/follow-through-directive-gate.sh:81`: matches `gh issue create` only, so the
  post-merge `gh issue edit` of #12911 is not gated by it; the plan re-runs the parser itself.

### Institutional learnings applied

- `2026-09-17-followthrough-directive-on-existing-issue-three-silent-traps.md`: enrolling an
  existing issue needs the `follow-through` label (the sweeper lists by label), exactly one
  directive, column 0, outside a fence.
- `logic-errors/2026-10-05-closed-set-exit-5-reopened-trackers-and-my-probe-suite-never-ran-the-sweepers-entry.md`:
  the suite runs the probe by direct exec under `env -i` (shebang and exec bit exercised), not
  `bash <probe>`.
- `2026-10-22-a-verdict-function-inside-command-substitution-cannot-exit-and-an-echoing-stub-inflated-my-counts.md`:
  never `exit` from inside `$( )`; capture `|| rc=$?` and anchor stub-output greps at `^`.
- `2026-10-06-an-argv-bearer-sweep-needed-a-ratchet-a-token-shape-guard-and-a-process-substitution-not-a-pipe.md`:
  bearer via `--config -` fed by process substitution, plus the token-shape guard.
- `2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`: fixtures
  use the measured wire fields (`billingPeriodStart`, `categories.uptime.usage`, float `reserved`);
  type-check with `type == "number"`, never `//`.
- `2026-11-08-a-locale-ordered-regex-range-and-a-probe-that-matched-the-prose-on-its-own-line.md`:
  require exactly one matching ledger line; compare the extracted cell, never a substring of the
  line (the Notes cell already contains `50.06` in prose).
- `2026-09-25-a-fixture-suite-cannot-see-that-the-probe-can-no-longer-take-its-reading.md`: a green
  suite certifies logic only. Here the live read is proven locally with a scope-subset token (Phase
  3 step 3), and the CI token's own read by the first qualifying sweep; a pre-enrollment dry run was
  cut at plan review (it needed a temporary directive and two body edits to learn 16 days early what
  the first sweep reports as a named CANNOT ESTABLISH).
- `2026-05-19-sentry-401-is-not-unowned-verify-token-scope-first.md`: map 401/403 to a message that
  names the token and its scope, not to "org missing".

### CLAUDE.md / AGENTS.md conventions

`hr-technical-fork-is-not-an-operator-question` (all forks went to the CTO, table in
`specs/feat-one-shot-12911-billing-reread-followthrough/decision-challenges.md`),
`hr-no-dashboard-eyeball-pull-data-yourself` (the probe reads the API, not the dashboard),
`cq-test-fixtures-synthesized-only`, `cq-write-failing-tests-before`, `hr-github-app-auth-not-pat`
(no new token), `wg-use-closes-n-in-pr-body-not-title-to` (the PR says `Ref #12911`, never
`Closes`).

### Community / functional overlap

No uncovered stack (bash + jq + git). `functional-discovery` found no registry skill or agent that
reads Sentry billing usage or drives this sweeper. Nothing installed.

## Problem Statement

PR #12844 deleted four Sentry uptime monitors on 2026-11-18. The billing period then running
(2026-11-17 to 2026-12-16) still counts them, so the 2026-12-01 read gave `usage = 5`. Only the next
period (it starts 2026-12-17) can show the cut landed in billing, and only after that read can the
Sentry Team ledger row honestly move from 54.06 to 50.06. Today that re-read lives in prose on
#12911 and depends on someone remembering it. The follow-through sweeper exists for exactly this
shape: a dated, machine-checkable close condition.

## Proposed Solution

One probe, `scripts/followthroughs/sentry-uptime-billing-12911.sh`, plus its fixture suite, both
registered in CI. No workflow, secret, Sentry, Better Stack or Terraform change. After merge, #12911
gets the `follow-through` label and one column-0 directive, and the sweeper's own awk parser is run
against the live body to prove it extracts.

### Verdict table (the probe's exit contract)

Rulings D1, D2, D6, D7, D8 and D9 (CTO agent, 2026-12-01) refine the brief's exit codes; the two
overrides of the brief's literal codes carry `operator (scope)` rows D1a and D2a in
`decision-challenges.md`. The probe initialises `rc=3`; rows are evaluated top to bottom, the first
match decides, and the chain ends in an `else` that keeps `rc=3`, so an input no row names can never
fall through to 0. Read failures (V2 to V4) are evaluated before the period gate (V5), so a failed
read is always CANNOT ESTABLISH, never NOT YET (T24).

| # | Condition | Exit | Sweeper renders |
|---|---|---|---|
| V1 | xtrace on while `SENTRY_ACTIONS_RO_TOKEN` is set | 78 | TRANSIENT |
| V2 | token empty or not bearer-shaped (`_bearer_ok` fails) | 3 | CANNOT ESTABLISH, names the token |
| V3 | curl fails (any rc != 0, incl. 28 timeout and 63 size cap, even when `-w` printed `200`), HTTP != 200 (401/403 named as a token-scope problem), body not exactly one JSON object (`jq -s 'length == 1 and (.[0] \| type) == "object"'`, so `{}{}` fails), `billingPeriodStart` not `^[0-9]{4}-[0-9]{2}-[0-9]{2}$`, `.categories.uptime.usage` or `.categories.monitorSeats.usage` not a non-negative whole number, or either category's `reserved` not a non-negative whole number (D9: the derived figure must be computable) | 3 | CANNOT ESTABLISH |
| V4 | ledger read fails: `origin/main` unresolvable, path absent at that ref, the anchored `Sentry Team` row matches 0 or 2+ times, or the Amount cell is not `^[0-9]+\.[0-9]{2}$` | 3 | CANNOT ESTABLISH |
| V5 | `billingPeriodStart` < `2026-12-16` (string compare of a validated date) | 2 | NOT YET |
| V6 | qualifying period, `usage == 0` | 3 | CANNOT ESTABLISH: "the app uptime monitor is not billed: it may be missing, or the period has just rolled over; read the next sweep" |
| V7 | qualifying period, `usage > 1` | 1 | FAIL, names condition (1); also names condition (2) when the Amount is not `50.06` |
| V8 | qualifying period, `usage == 1`, Amount != `50.06` | 5 | ACTION REQUIRED (message A or B below) |
| V8b | qualifying period, `usage == 1`, Amount == `50.06`, `derived_amount` != `50.06` (D9) | 5 | ACTION REQUIRED (message B) |
| V9 | qualifying period, `usage == 1`, Amount == `50.06`, `derived_amount` == `50.06` | 0 | PASS, the sweeper closes the tracker |

**Number handling (jq prints `1.0` for a float literal, and bash arithmetic rejects it).** jq
validates each count with `type == "number" and . >= 0 and . == floor`, then emits it as
`floor | tostring`; bash re-checks every emitted count against `^[0-9]+$` before any arithmetic. So
`reserved: 1.0` on the wire prints as `uptime_reserved=1`. Every jq call sends its stderr to
`/dev/null`: the sweeper merges probe stderr into the public comment, and jq quotes offending
string values in its errors (`string ("<value>") cannot be parsed as a number`, measured by the
security review). The prologue exports `LC_ALL=C` so the `[0-9]` regexes and the V5 string
compare do not depend on a local run's locale.

**Output order.** The verdict text first (V8's message block last within it), then, as the final
line of every run, one summary line built only from validated tokens (dates that passed the date
regex, whole numbers, the Amount cell that passed its regex), never from raw response text:

```text
SENTRY_UPTIME_BILLING period_start=<date|?> period_end=<date|?> renewal=<date|?> uptime_usage=<n|?> uptime_reserved=<n|?> uptime_on_demand_qty=<n|?> cron_seats_usage=<n|?> cron_seats_reserved=<n|?> ledger_amount=<x|?> derived_amount=<x|?> verdict=<word>
```

`period_end` and `renewal` go through the same date regex and print `?` when they fail; neither
decides a verdict. The whole output stays under 3,500 bytes, so the sweeper's 4 KB comment tail
always holds the first line and the summary line (the sweeper keeps `tail -c 4000` of the probe's
combined stdout and stderr).

`derived_amount` (rulings D7 and D9) is computed in integer cents:
`2900 + max(cron_seats_usage - cron_seats_reserved, 0) * 78 + max(uptime_usage - uptime_reserved, 0) * 100`.
Today's read gives `2900 + 27 * 78 + 4 * 100 = 5406`, that is `54.06` (T4 pins it). Since D9 it is
not only a diagnostic: V9 also requires it to equal `50.06` (stricter than the brief's two
conditions, never looser; the literal is unchanged), and a missing or malformed input to it is V3
(exit 3), never a pass on the two brief conditions alone.

### The exit-5 messages (the exact ledger edit)

Every `<placeholder>` below is filled only from a value that already passed its V3 or V4 check
(`<current amount>` from the Amount regex, `<start>`/`<end>`/`<renewal>` from the date regex,
counts from `^[0-9]+$`); a value that failed prints `?` or, for `<renewal>`, drops step 3.

The two exit-5 cases open with different first lines, because the sweeper heading reads only
"ACTION REQUIRED" for both and one says "write 50.06" while the other says "do not".

**Message A** (V8 with `derived_amount` == `50.06`). First line:
`Billing confirmed: Sentry uptime usage is 1 for the period starting <start>. One ledger edit is owed.`
Then the edit, content per the COO assessment:

1. File `knowledge-base/operations/expenses.md`, the row beginning
   `| Sentry Team | Sentry | observability |`.
2. Amount cell: `<current amount>` → `50.06`.
3. Renewal Date cell → `<period_end>` (the billing period end, the convention the row already
   follows: `2026-12-16` for the period 2026-11-17 to 2026-12-16; omitted when `period_end=?`, and
   the steps are then renumbered).
4. Append to the end of the Notes cell (escape any `|` as `\|`):
   `**<UTC date of the run> (#12911):** Amount <current> → 50.06, read live (GET /customers/jikigai-eu/, period <start>[ to <end>]): uptime usage 1 (reserved <n>), cron seats usage <n> (reserved <n>).`
5. Bump the file's `last_updated:` front-matter date. Add no `<!-- estimate ... -->` marker: the
   figure is a live read, not an estimate.
6. Land it as a PR to main that says `Ref #12911` (never a closing keyword); the next daily sweep reads it and closes the tracker.

**Message B** (V8 or V8b with `derived_amount` != `50.06`, for example `53.18` after #12386 arms four
more cron monitors). First line:
`Do NOT edit the ledger to 50.06: the figure derived from the live counts is <derived_amount>.`
When the ledger on origin/main ALREADY reads `50.06` (D9), the first line is instead
`The ledger on origin/main reads 50.06, but the figure derived from the live counts is <derived_amount>: restate both the ledger Amount and this probe's close figure.`
Then: the close figure in this probe must be restated (operator scope, row D7a of this branch's
`decision-challenges.md`) and the probe's literal edited in a PR. Exit code stays 5.

### Credential and transport

- Token: `SENTRY_ACTIONS_RO_TOKEN` only (ruling D4). Never named: the retired vendor env-var name
  (lint rule 2). No Doppler call in the probe.
- `curl --disable --noproxy '*' -sS --max-time 30 --max-filesize 1048576 -o "$body" -w '%{http_code}' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN")`,
  with `body` under a `mktemp -d` removed by an `EXIT` trap (the model's `/tmp/ck.json` is a shared
  fixed path; do not copy it).
- URL pinned as a literal: `https://jikigai-eu.sentry.io/api/0/customers/jikigai-eu/` (the same
  destination pin as `sentry-alert-live-fidelity.sh`; no env-controlled host).
- Local run (header comment, not code): `git fetch origin main`, then
  `doppler run -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV bash --norc -c 'SENTRY_ACTIONS_RO_TOKEN="$SENTRY_ISSUE_RO_TOKEN" scripts/followthroughs/sentry-uptime-billing-12911.sh'`.
  The single quotes keep the value off argv; the child shell expands it into the probe's
  environment; `env -u SHELLOPTS -u BASH_ENV` and `--norc` stop an exported xtrace from printing the
  assignment before the probe's own refusal runs. `prd_terraform` is the config the token was
  measured in. That token's scopes are a subset of the CI token's, so a local 200 is a lower bound.
  Paste stdout only into the PR body.

### Ledger read

`cd "$ROOT"` (repo root derived from the script's own path; no env seam: the suite copies the probe
into a fixture repo instead, as `git-data-reboot-evidence-landed-8210.test.sh` does), then
`git show-ref --verify -s refs/remotes/origin/main` (an exact ref name: `rev-parse` would fall back
to a tag or branch literally named `refs/remotes/origin/main`) and `git show <that sha>:knowledge-base/operations/expenses.md`.
The probe does not fetch: `actions/checkout` in the sweeper writes `refs/remotes/origin/main` for a run
on main at any depth, and the local-run recipe fetches first. Match each line by a literal prefix on
`| Sentry Team | Sentry | observability | ` (anchored at the line start), take the Amount as the cell up
to the next ` |`, count matches, and require exactly one; compare it as a string to `50.06`.

## Files to Create

- `scripts/followthroughs/sentry-uptime-billing-12911.sh` (mode 100755): the probe, built from
  `plugins/soleur/skills/ship/references/followthrough-stub-template.sh` with the narrowed xtrace
  hatch of `sentry-checkins-3859.sh` (refuse only when `${SENTRY_ACTIONS_RO_TOKEN:+x}` is set). Header
  states: tracker, exit contract (the verdict table), credential posture, local-run recipe, that a
  sweeper PASS close is not re-run (`closed_precheck`) while a human close as completed is re-run for up
  to 14 days (exit 1 reopens, exit 5 comments; a close as not planned is never re-run), and a `RETIREMENT:` line: retire after a sweeper PASS
  close (or 14 days after a human close); remove the `follow-through` label, then this file, its
  `.test.sh`, the `run_suite` line and comment in `scripts/test-all.sh`, the argv-bearer
  `DELEGATED_MANIFEST` row with `EXPECTED_TESTS` one lower, then re-run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to drop the TSV
  rows; re-census with `git grep sentry-uptime-billing-12911`.
- `scripts/followthroughs/sentry-uptime-billing-12911.test.sh` (mode 100755): fixture suite (see
  Test Scenarios). curl PATH shim modelled on `anthropic-admin-key-6297.test.sh` (records argv and
  stdin per call). Fixture repo built under `git_fixture_env` from
  `plugins/soleur/test/lib/git-fixture-env.sh` (never a hand-rolled git env), with the probe copied
  to `scripts/followthroughs/` inside it and `refs/remotes/origin/main` set by `git update-ref` (no
  remote), as `git-data-reboot-evidence-landed-8210.test.sh:70-101` does. The probe runs by **direct
  exec** of that copy under `env -i PATH="$stubdir:/usr/bin:/bin" HOME="$tmp"
  SENTRY_ACTIONS_RO_TOKEN=<synthetic>`, and an anti-vacuity floor on the pass count is printed
  outside the helpers.

## Files to Edit

- `scripts/test-all.sh`: one `run_suite "scripts/sentry-uptime-billing-12911" bash scripts/followthroughs/sentry-uptime-billing-12911.test.sh`
  line with a one-line comment, placed with the other probe suites (after the
  `legacy-cf-final-charge-13198` entry).
- `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`: one row each, written by
  `python3 scripts/regenerate-shard-manifest.py --incremental --write` (never hand-edited).
- `plugins/soleur/test/preflight-discoverability-test.test.ts`: bump `BASELINE_DECLARED_PROBES`
  by one, with the PLACEMENT / TRUTH / NO SUBSTITUTE comment its siblings carry. This plan's
  `discoverability_test` declares `credentials_required`, and that test counts every declaring plan
  on disk (measured at plan review: it reads `Received: 103` against 102). Measure again at work
  time and set the constant to the `Received` value.

- `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh` and `tests/scripts/test-argv-bearer-sweep.sh`
  (added at work time, found by the affected gate): the sweep requires every credentialed followthrough probe to be
  classified once and pins every inline `_bearer_ok` to the canonical text. The probe joins `DELEGATED_MANIFEST`
  (its own suite records curl stdin) and `EXPECTED_TESTS` moves 826 -> 827 (measured: 827 passed, 0 failed).

Not edited, by ruling D4: `.github/workflows/scheduled-followthrough-sweeper.yml` (the secret is
already bound). Not edited: `knowledge-base/operations/expenses.md` (the 50.06 edit is owed only
after the 2026-12-17 read; message A prescribes it then).

## Implementation Phases

### Phase 1: failing suite first (`cq-write-failing-tests-before`)

1. Write `sentry-uptime-billing-12911.test.sh` with every row of Test Scenarios, the curl shim, the
   fixture-repo builder and the floor. Fixtures are synthesized JSON with the measured wire fields
   (`billingPeriodStart`, `billingPeriodEnd`, `renewalDate`, `categories.uptime.{usage,reserved}`
   with `reserved` as `1.0`, `categories.monitorSeats.{usage,reserved}`); the token is a synthetic
   string such as `ft12911-synthetic-token`.
2. Run it against a probe that does not exist yet: it must fail.

### Phase 2: the probe

1. Copy the template, set the header, narrowed xtrace hatch, `_bearer_ok`.
2. Implement the API read, the ledger read and the verdict table in order V1 to V9 with `rc=3`
   initialised and a final `else`. Every verdict function returns a code; the top level exits. No
   `exit` inside `$( )`.
3. `chmod 755` both files and `git add --chmod=+x` so the index records 100755.

### Phase 3: registration and local gates

1. Add the `run_suite` line; run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
2. Run: the suite; `bash scripts/lint-followthrough-varq-ban.sh`;
   `python3 scripts/lint-shell-trace-credential-refusal.py` (as `test-all.sh` invokes it);
   `bash scripts/followthrough-exec-bit.test.sh`;
   `bash plugins/soleur/test/scripts-shard-totality.test.sh`; `shellcheck` on both files; then bump
   `BASELINE_DECLARED_PROBES` and run `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`.
3. One live read-only run of the probe with the local-run recipe above (stdout only). Expected today: exit 2,
   `period_start=2026-11-17`, `uptime_usage=5`, `uptime_reserved=1`, `ledger_amount=54.06`,
   `derived_amount=54.06`. Record the output in the PR body.

### Phase 4: after merge (agent-run, no operator step)

1. Confirm the probe is on main: `git fetch origin main && git show origin/main:scripts/followthroughs/sentry-uptime-billing-12911.sh | head -1`.
2. Confirm #12911 still has no directive (`gh issue view 12911 --json body --jq .body | grep -c 'soleur:followthrough'` prints `0`).
3. Append the directive once, as the last line of the body (column 0, outside any fence):
   `<!-- soleur:followthrough script=scripts/followthroughs/sentry-uptime-billing-12911.sh earliest=2026-12-17T00:00:00Z secrets=SENTRY_ACTIONS_RO_TOKEN -->`
   via `gh issue view 12911 --json body --jq .body > "$f"`, then `printf '\n%s\n' "$directive" >> "$f"`,
   then `gh issue edit 12911 --body-file "$f" --add-label follow-through`. The existing text is
   unchanged; the only addition is a blank line and the directive line.
4. Re-run the sweeper's own parser against the live body:
   `source <(sed -n '/^parse_directive() {/,/^}/p' scripts/sweep-followthroughs.sh); gh issue view 12911 --json body --jq .body | parse_directive`.
   Expected exactly three lines and no `__sweeper_meta__` line:
   `script scripts/followthroughs/sentry-uptime-billing-12911.sh`,
   `earliest 2026-12-17T00:00:00Z`, `secrets SENTRY_ACTIONS_RO_TOKEN`.
   Also confirm `gh issue view 12911 --json labels --jq '[.labels[].name] | index("follow-through")'` is not null.
5. Post one comment on #12911 recording the parser output. Leave #12911 open; the PR body says
   `Ref #12911`.
6. The CI token's read of the billing endpoint is first measured by the 2026-12-17 18:00 UTC sweep.
   A 401 or 403 there exits 3, names the token in the #12911 comment and keeps the issue open; the
   next session spawns the CTO with that evidence (D4 said such a run changes its ruling).
7. Enrollment liveness, for any session on or after 2026-12-17 18:00 UTC (recorded in the step 5
   comment so it is not lost): `gh issue view 12911 --json comments --jq '[.comments[].body | select(startswith("### Sweeper run:"))] | length'`
   is at least 1. Zero means the sweeper skipped the tracker silently (label removed, directive
   lost, or the open set truncated; the known class is #6470) and step 3 is re-done.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| New GitHub secret mirrored from Doppler `SENTRY_IAC_AUTH_TOKEN` | Widens a write-capable IaC credential's exposure for one GET; the existing read-only binding covers it (D4) |
| Read the working-tree `expenses.md` | Wrong answer on a local branch run; `origin/main` is what the brief names (D5) |
| GitHub contents API for the ledger | Adds a `GH_TOKEN` dependency for a file the checkout already holds (D5) |
| Split the ledger check into its own tracker | Two trackers for one edit; exit 5 with the exact edit covers it (D3) |
| Close on `ledger == derived_amount` instead of `50.06` | Changes the operator's stated close figure; recorded as `operator (scope)` row D7a, with the probe warning when they diverge |

## Technical Considerations

- **No architecture decision.** A new probe in an existing sweeper, reusing an existing credential
  class (ADR-031 `actions-read-prd`) against one more read-only endpoint of the same org. No ADR or
  C4 change: the Sentry container and the GitHub Actions sweeper already exist in
  `knowledge-base/engineering/architecture/diagrams/model.c4`, and no actor, external system or
  relationship is added (the sweeper already reads Sentry with this token).
- **No new autonomous task surface** (no new workflow, schedule, Inngest function or timer), so no
  `## Task Design` section. No persistent store or new cross-component connection (the probe makes
  one HTTPS GET the sweeper already makes to other Sentry endpoints), so no `## Encryption Posture`.
- **No regulated data.** The billing response carries org plan and usage counts, no personal data;
  the probe prints only validated numeric and date tokens. No GDPR gate trigger fires.
- **Performance.** One GET (`--max-time 30`) and one local `git show`, well inside the sweeper's
  300 s per-probe cap. The probe does not fetch (cut at plan review).
- **Sweeper population effect.** Enrolling #12911 adds one probe to the daily `sweep` arm and one
  more consumer of `SENTRY_ACTIONS_RO_TOKEN`; the token-rotation runbook's "dispatch the sweep, read
  the verdicts" step covers it with no change (it reads every enrolled tracker).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The operator either sees
  #12911 close while the ledger or billing is wrong (a false PASS), or sees it stay open with a
  daily comment. The suite's V-rows and the guard contract below exist to make the first impossible.
- **If this leaks, the user's data is exposed via:** a `SENTRY_ACTIONS_RO_TOKEN` value printed into
  the public #12911 comment would let anyone read the org's Sentry events (titles, messages, stack
  context; user email and IP are null per ADR-031's 2026-09-11 measurement). Prevented by stdin
  transport, the xtrace refusal, and printing only validated tokens with every jq error sent to
  `/dev/null` (jq quotes offending values in its errors, and the sweeper posts stderr too).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** an internal operations tracker with no user-data path and
  no sensitive-path file in the diff; the one exposure vector is closed by three independent
  controls, each pinned by a suite row.

## Observability

```yaml
liveness_signal:
  what: "the sweeper's daily '### Sweeper run: <VERDICT>' comment on #12911 (layer 6, GitHub Actions + issue comment), carrying the probe's SENTRY_UPTIME_BILLING summary line"
  cadence: "daily at 18:00 UTC from 2026-12-17 (cron '0 18 * * *')"
  alert_target: "GitHub issue #12911 comment (operator notification); a missing or empty secret also reds the workflow run"
  configured_in: ".github/workflows/scheduled-followthrough-sweeper.yml and the #12911 body directive"
error_reporting:
  destination: "the #12911 comment heading (layer 6): CANNOT ESTABLISH (exit 3) with a named cause, FAIL (exit 1), ACTION REQUIRED (exit 5)"
  fail_loud: "'CANNOT ESTABLISH' plus the cause line (for example 'HTTP 403 from the Sentry billing endpoint: SENTRY_ACTIONS_RO_TOKEN lacks org:read or was revoked')"
failure_modes:
  - mode: "CI token cannot read /customers/ (401 or 403)"
    detection: "V3 exit 3 naming the token, in the #12911 sweeper comment and the workflow run log 'issue #12911: ... exit=3' line (layer 6); first measured by the 2026-12-17 18:00 UTC sweep"
    alert_route: "#12911 comment"
  - mode: "Sentry renames or retypes billingPeriodStart, usage or reserved"
    detection: "V3 exit 3 (strict date regex and whole-number checks), never a silent pass; #12911 comment + run log exit=3 line (layer 6)"
    alert_route: "#12911 comment"
  - mode: "ledger row renamed, duplicated or removed, or origin/main unresolvable"
    detection: "V4 exit 3; #12911 comment + run log exit=3 line (layer 6)"
    alert_route: "#12911 comment"
  - mode: "app uptime monitor missing from billing, or the period just rolled over (usage 0)"
    detection: "V6 exit 3 with its message; #12911 comment (layer 6)"
    alert_route: "#12911 comment"
  - mode: "secret unbound, empty or renamed in the workflow env (sweeper Guard 3)"
    detection: "sweeper posts 'REQUIRED SECRET MISSING' on #12911, emits ::error:: and reds the run (layer 6); the probe never runs"
    alert_route: "#12911 comment + failed-run notification"
  - mode: "probe exceeds the sweeper's 300 s per-probe cap"
    detection: "sweeper kills it and renders CANNOT ESTABLISH with 'did not finish within 300s' on #12911 (layer 6)"
    alert_route: "#12911 comment"
  - mode: "probe refuses under xtrace (exit 78)"
    detection: "renders TRANSIENT on the open tracker (#12911 comment, layer 6); posts nothing while closed"
    alert_route: "#12911 comment"
  - mode: "tracker silently un-enrolled (label removed, directive lost, open set truncated)"
    detection: "only a sweeper log line today (the known class is #6470); Phase 4 step 7 counts '### Sweeper run:' comments on #12911 after 2026-12-17"
    alert_route: "uncovered by an alert; tracked by #6470"
  - mode: "sweeper stops running (workflow disabled or schedule never fires)"
    detection: "no run, so no failed-run notification either; no sweeper heartbeat exists (#8349)"
    alert_route: "uncovered by an alert; tracked by #8349"
logs:
  where: "GitHub Actions run logs of 'Scheduled: Follow-Through Sweeper' (the 'issue #12911:' lines) and the last 4,000 bytes of probe output in each #12911 comment"
  retention: "Actions logs 90 days (repo default); issue comments indefinitely"
discoverability_test:
  command: "bash scripts/followthroughs/sentry-uptime-billing-12911.sh"
  expected_output: "period_start=20"
  credentials_required: "SENTRY_ACTIONS_RO_TOKEN (Sentry org:read, GitHub secret) - Sentry serves billing usage only behind an authenticated org-scoped token; no unauthenticated endpoint exposes it"
```

## Guard Contract

The probe is a gate: its exit 0 makes the sweeper close the tracker. Its suite carries the anti-vacuity floor.

### Guard 1 — sentry-uptime-billing-12911 close gate

**Property.** The probe exits 0 if and only if one valid billing read shows a period starting on or
after 2026-12-16 with `categories.uptime.usage == 1` and a derived figure of exactly 50.06, and exactly one `Sentry Team` ledger row on
`origin/main` has the Amount cell `50.06`; every failed or partial read exits non-zero.

**Assembly.** Two input chokepoints and one output chokepoint. Inputs: the single `curl` call
(one pinned URL, one body file) and the single `git show <sha>^{commit}:knowledge-base/operations/expenses.md`
read after `git show-ref --verify` resolves `refs/remotes/origin/main`, whose lines all pass through one
anchored-prefix loop that counts matches. Output: the verdict
function returns a code and the script has exactly one top-level `exit "$rc"`, plus the V1 xtrace
`exit 78` in the prologue (before any read). The suite reaches the probe only through direct exec
under `env -i`, the way `scripts/sweep-followthroughs.sh` launches it.

**Mutation matrix:**

| # | Mutation (to the probe) | Expected |
|---|---|---|
| 1 | delete the V6 arm (usage 0 then falls to V9's `== 1` test and the final `else`) | RED: T9 expects the V6 message, the `else` gives a bare 3 |
| 2 | ledger loop stops at the first matching row: fixture has a compliant `50.06` row then a second `Sentry Team` row `54.06` | RED: T17 |
| 3 | V5 compares the period start against `2026-11-17` (current period qualifies) with usage 1 and ledger 50.06 | RED: T3 |
| 4 | Amount compared as a substring of the whole line (Notes prose contains `50.06`) with Amount cell `54.06` | RED: T7 (T19 was removed as its duplicate) |
| 5 | curl non-zero rc ignored and a stale or empty body parsed | RED: T29, T30 |
| 6 | the token moved from stdin config to `-H` on argv | RED: T22 |
| 7 | a verdict `exit` moved inside `$( )` (subshell exit swallowed, script falls through) | RED: T12, T16 |
| 8 | V9 drops the `derived_amount == 50.06` check (D9) | RED: T27 |
| 9 | `rc` initialised to 0 instead of 3 with the final `else` removed | RED: T28 (malformed `monitorSeats` must not pass) |
| 10 | guard's own dispatch: suite runs zero cases or the probe copy is not executable | RED: anti-vacuity floor (pass count below the row total) and the `[[ -x "$probe_copy" ]]` precheck |

**Harness rows:**

| # | Harness edit / input | Expected |
|---|---|---|
| H1 | curl shim ignores the per-case fixture and always serves the PASS body | RED: T3 to T18 expect non-zero exits (no separate in-suite case needed) |
| H2 | must-PASS, non-canonical (T20): period `2027-01-17`, `reserved` integer `1`, unknown extra fields, Notes with `\|` | PASS (exit 0) |
| H3 | must-PASS boundary (T2): period start exactly `2026-12-16` | PASS (exit 0) |

**Anchor.** The literals `2026-12-16` and `50.06` live in the probe and its suite, so one diff can
move both. What must also move for a weakening to pass: the #12911 body ("should read 50.06",
outside this repo) and row D7a of `decision-challenges.md`, which says a changed close figure is an
operator scope decision recorded before the literal changes.

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries under
`plugins/soleur/test/` run in no gate; its body cites `scripts/test-all.sh`). **Acknowledge:**
different concern (unregistered mutation batteries); this plan only adds one `run_suite` line and
leaves #7942 open.

## Domain Review

**Domains relevant:** Engineering, Operations

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled D1 to D8 (table in `decision-challenges.md`): exit 3 for failed
reads, exit 5 when only the ledger is owed, one probe, reuse `SENTRY_ACTIONS_RO_TOKEN` with no
workflow change, read the ledger from `origin/main`, period gate at 2026-12-16 with usage 0 as
CANNOT ESTABLISH, keep 50.06 with a derived-figure diagnostic, close on `usage == 1` alone. D9 (follow-up after the plan consult): V9 also requires the
derived figure to equal 50.06, else exit 5; missing billing-count fields exit 3. Open
risk it flagged: the CI token's read of `/customers/` is inferred from a narrower token's 200;
the first qualifying sweep measures it (Phase 4 step 6).

### Operations

**Status:** reviewed
**Assessment:** COO agent: the V8 edit must also move the Renewal Date cell to the API's
`renewalDate` (superseded: the row records the period end; see Review Amendments), bump the file's `last_updated:`, add no estimate marker, and escape `|` in the note
(only `scripts/expenses-verify-by-check.sh` lints the ledger, and it reads estimate markers only).
The billable arithmetic must subtract the reserved slot for both cron seats and uptime (done in
`derived_amount`). It also argued for closing on the derived figure instead of 50.06; that changes
the operator's stated close figure, so it is recorded as `operator (scope)` row D7a and not applied.

No Product/UX gate: no UI surface in Files to Create or Files to Edit.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Enroll the 2026-12-16 Sentry billing re-read on #12911 in the follow-through sweeper." [brief] | Files to Create (probe) + Phase 4 steps 3-4 | mapped |
| 2 | "Ref #12911, never close it in the PR; the sweeper closes it when the probe passes." [brief] | Phase 4 step 5; AC "PR body says Ref #12911" | mapped |
| 3 | "one probe script under scripts/followthroughs/ (named <short-name>-12911.sh, built from plugins/soleur/skills/ship/references/followthrough-stub-template.sh, modelled on scripts/followthroughs/sentry-checkins-3859.sh)" [brief] | `scripts/followthroughs/sentry-uptime-billing-12911.sh`, Phase 2 | mapped |
| 4 | "its tests" [brief] | `sentry-uptime-billing-12911.test.sh`, `run_suite` line, shard rows, Phase 1 and 3 | mapped |
| 5 | "wiring any new secret into .github/workflows/scheduled-followthrough-sweeper.yml" [brief] | none needed: ruling D4 reuses the bound `SENTRY_ACTIONS_RO_TOKEN` | descoped — justification: no new secret exists to wire; the existing binding at line 139 is the one the probe declares |
| 6 | "After merge, add the `follow-through` label and a column-0 `<!-- soleur:followthrough script=... earliest=2026-12-17T00:00:00Z secrets=... -->` directive to the #12911 body" [brief] | Phase 4 steps 2-3 | mapped |
| 7 | "re-run the sweeper's awk parser against the live body to confirm it extracts" [brief] | Phase 4 step 4 | mapped |
| 8 | "exit 0 only when BOTH hold: (1) ... `.categories.uptime.usage` ... is 1 for a billing period that starts on or after 2026-12-16; (2) the Sentry row in knowledge-base/operations/expenses.md on origin/main reads 50.06" [brief] | Verdict table V5, V9; Guard 1 | mapped |
| 9 | "Exit 1 when the usage is still above 1 or the ledger row is unchanged (name which)" [brief] | V7 (exit 1, names both); V8 exit 5 for the ledger-only case per D2/D2a | mapped |
| 10 | "exit 2 on any API or Doppler read failure (never read a failed read as a pass)" [brief] | V2-V4, V6 exit 3 per D1/D1a; no Doppler read in the probe per D4 | mapped |
| 11 | "Find the billing endpoint and token from scripts/sentry-alert-live-fidelity.sh and Doppler prd / prd_terraform." [brief] | Research Insights, Premise Validation (measured) | mapped |
| 12 | "Pass the token through stdin config, never argv." [brief] | Credential and transport; Guard 1 row 6 | mapped |
| 13 | "If condition (2) cannot be met without a human edit, the probe's failure message names the exact ledger edit, and the decision on whether to split (2) out is a technical ruling for soleur:engineering:cto" [brief] | V8 message; ruling D3 | mapped |
| 14 | "Do not change any Sentry, Better Stack or Terraform resource, and dispatch no infra apply or deploy by hand." [brief] | no dispatch of any kind; the only live call is a read-only GET (Phase 3 step 3); no resource touched | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/followthroughs/sentry-uptime-billing-12911.sh` | asks 3, 8-13 | asked |
| `scripts/followthroughs/sentry-uptime-billing-12911.test.sh` | ask 4 | asked |
| `scripts/test-all.sh` `run_suite` line | — | inferred — justification: probe suites are not in `SUITE_GLOBS`; an unregistered suite gates nothing (the orphan-suite class), so "its tests" requires it |
| `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` rows | — | inferred — justification: `scripts-shard-totality.test.sh` fails any `run_suite` label without a row |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` ratchet bump | — | inferred — justification: the plan's `credentials_required` declaration moves the repo-global `BASELINE_DECLARED_PROBES` count; without the bump the full bun battery reds |
| Phase 4 step 5 tracker comment (parser output only) | ask 7 ("confirm it extracts") | asked |
| `derived_amount` diagnostic and V8 Renewal/last_updated wording | ask 13 ("names the exact ledger edit") | asked |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur` (one ratchet constant), `knowledge-base` (this plan, tasks and decision record only)
- Planned files: 6 code files (probe, suite, `test-all.sh`, two TSVs, the ratchet test) | Estimated changed lines: ~460
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Pre-merge

- [x] `scripts/followthroughs/sentry-uptime-billing-12911.sh` and `.test.sh` exist with index mode
      100755 (`git ls-files -s scripts/followthroughs/sentry-uptime-billing-12911*` shows `100755`
      twice).
- [x] `bash scripts/followthroughs/sentry-uptime-billing-12911.test.sh` exits 0 and prints
      `<N> passed, 0 failed` with N equal to the floor, and the suite was seen failing before the
      probe existed (Phase 1).
- [x] Every verdict row V1-V9 (V8b included) and every Guard 1 matrix row names a suite case, and
      every case runs the probe copy in the fixture repo by direct exec under `env -i`.
- [x] Every case's output ends with the `SENTRY_UPTIME_BILLING ... verdict=<word>` line, and no
      count in it prints with a decimal point.
- [x] The suite asserts the synthetic token never appears in any recorded curl argv and appears
      exactly once on curl stdin as `header = "Authorization: Bearer <token>"`.
- [x] The suite asserts a canary string placed in an unvalidated response field never appears in
      the probe's output.
- [x] `bash scripts/lint-followthrough-varq-ban.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`,
      `bash scripts/followthrough-exec-bit.test.sh` and
      `bash plugins/soleur/test/scripts-shard-totality.test.sh` exit 0.
- [x] `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` passes with
      `BASELINE_DECLARED_PROBES` bumped by one and a comment naming this plan.
- [x] `scripts/test-all.sh` carries exactly one `run_suite "scripts/sentry-uptime-billing-12911"`
      line, and both TSVs carry exactly one `scripts/sentry-uptime-billing-12911` row
      (`grep -c` = 1 in each of the three files).
- [x] `git diff --name-only origin/main...HEAD` lists no `.github/workflows/` file, no
      `apps/*/infra/` file and no `knowledge-base/operations/expenses.md`; every other path in it is
      one of the six planned code files, the two argv-bearer sweep files (see Files to Edit), or under `knowledge-base/project/` (plan, `tasks.md`,
      `decision-challenges.md`, `session-state.md`, and any `knowledge-base/INDEX.md` the pipeline
      regenerates).
- [x] A local read-only live run (recipe in the probe header) exits 2 and prints
      `period_start=2026-11-17` and `ledger_amount=54.06`; the output is pasted into the PR body.
- [ ] The PR body says `Ref #12911` and contains no `Closes`/`Fixes`/`Resolves` keyword for 12911,
      and `gh pr view <PR> --json closingIssuesReferences --jq '.closingIssuesReferences'` prints `[]`
      after every body edit (GitHub's parser ignores negation, so a sentence explaining why the PR
      does not close the issue can still link it).

### Post-merge (agent-run)

- [ ] #12911 carries the `follow-through` label and exactly one column-0 directive with
      `earliest=2026-12-17T00:00:00Z` and `secrets=SENTRY_ACTIONS_RO_TOKEN`.
- [ ] `parse_directive` run on the live body prints exactly the three expected lines and no
      `__sweeper_meta__` line (Phase 4 step 4).
- [ ] #12911 is still OPEN after the PR merges.

## Test Scenarios

All `unit` layer (fixture suite, no network). Each runs the probe by direct exec under `env -i`
with a curl PATH shim and a temp git repo whose `refs/remotes/origin/main` holds the fixture
ledger. Default fixture unless stated: period `2026-12-17`..`2027-01-16`, `renewalDate`
`2027-01-17`, uptime `usage 1`, `reserved 1.0`, cron seats `usage 28`, `reserved 1.0`, HTTP 200,
ledger Amount `50.06`.

| # | Given | Then |
|---|---|---|
| T1 | defaults | exit 0; output has `uptime_usage=1`, `uptime_reserved=1` (not `1.0`), `ledger_amount=50.06`, `derived_amount=50.06`, `verdict=PASS` as the last line |
| T2 | period start `2026-12-16` (boundary, harness row H3) | exit 0 |
| T3 | period start `2026-12-15`, usage 1, ledger `50.06` | exit 2 |
| T4 | live-today shape: period `2026-11-17`, uptime usage 5, cron seats 28, ledger `54.06` | exit 2; prints `uptime_usage=5` and `derived_amount=54.06` (pins the uptime term) |
| T5 | usage 2, ledger `50.06` | exit 1; names the usage condition |
| T6 | usage 5, ledger `54.06` | exit 1; names both conditions |
| T7 | usage 1, ledger `54.06` | exit 5; first line is message A's; prints the Amount edit `54.06 → 50.06`, the Renewal Date edit to `2027-01-16` (the period end), the `last_updated` bump and the note text; total output under 3,500 bytes |
| T8 | usage 1, ledger `54.06`, cron seats usage 32 | exit 5; first line is message B's, naming `53.18`; no "→ 50.06" edit printed |
| T9 | usage 0 in a qualifying period | exit 3; the V6 message (monitor missing or period just rolled over) |
| T10 | uptime usage `"1"` (string); usage `1.5` | exit 3 each |
| T11 | `billingPeriodStart` `null`; `"2026-12-17T00:00:00Z"` | exit 3 each |
| T12 | HTTP 401; HTTP 403 | exit 3; output names `SENTRY_ACTIONS_RO_TOKEN` |
| T13 | HTTP 500; curl rc 28; body `not json`; body a JSON array | exit 3 each |
| T14 | token empty; token with a newline | exit 3 each; the curl shim's call log is empty |
| T15 | xtrace (`bash -x` launch) with the token set | exit 78; token absent from output |
| T16 | no `origin/main` ref in the fixture repo | exit 3 |
| T17 | ledger with no `Sentry Team` row; with two rows (first `50.06`, second `54.06`) | exit 3 each |
| T18 | Amount cell `50.1` | exit 3 |
| T19 | removed in review: every fixture row carries `50.06` in its Notes, so T7 already covers it | - |
| T20 | must-PASS variant (harness row H2): period `2027-01-17`, `reserved` integer `1`, unknown extra fields, Notes with `\|` | exit 0 |
| T21 | canary string in the response's `name`, `billingPeriodEnd` and `renewalDate` fields | canary absent from output; `period_end=?` and `renewal=?`; every other case also checks for the canary |
| T22 | argv/stdin recorder | token absent from argv; one stdin `header =` line with it; `--disable` is the first argument; `--config -` present |
| T24 | live-today period (`2026-11-17`) read from a 200 body **and** no origin/main ref (the ledger read fails) | exit 3, not 2: a read failure outranks NOT YET (a 401 returns before the period is parsed, so it cannot test the order) |
| T27 | usage 1, ledger `50.06`, cron seats usage 32 (derived `53.18`) | exit 5 (V8b, message B naming `53.18`) |
| T28 | `categories.monitorSeats` absent; `monitorSeats.reserved` a string; `categories.uptime.reserved` absent; `uptime.reserved` a string | exit 3 each, never 0 |

| T29 | HTTP 500, 401, 403 and curl rc 28 cases: the fake writes the full PASS body to the `-o` file and breaks only the status or rc | exit 3 each with the specific cause line (so mutation 5 goes red for the reason it names) |
| T30 | curl rc 63 (`--max-filesize`) with `-w` printing `200` and a truncated valid-looking body | exit 3 |
| T31 | body `{}{}` | exit 3 |
| T32 | uptime usage `-1`; `monitorSeats.usage` the canary string | exit 3 each; canary absent from stdout and stderr |
| T33 | `knowledge-base/operations/expenses.md` absent at `origin/main` (ref present) | exit 3 |
| T34 | xtrace launch with the token unset | not 78 (the refusal is narrowed to a set token) |
| T35 | usage 1, ledger `50.06`, `monitorSeats.usage` 0 (exercises the `max(..., 0)` clamp: derived `29.00`) | exit 5 (message B naming `29.00`) |
| T36 | T7 inputs with the canary as `renewalDate` and `billingPeriodEnd` | exit 5; Renewal Date step dropped; canary absent |

Assertion rules for the whole suite (from the deepen-plan test-design and security reviews):

- Every exit-3 row also asserts its specific cause line and `verdict=CANNOT ESTABLISH` in the summary
  line, because `rc=3` is the default and an exit code alone would pass with the check deleted. T5
  also asserts the ledger condition is **not** named.
- The curl fake accepts exactly the planned argv (`--disable` first, `--noproxy '*'`, `-sS`,
  `--max-time 30`, `--max-filesize 1048576`, `-o <file>`, `-w '%{http_code}'`, `--config -`, the
  literal URL) and exits 64 on anything else; every case asserts the fake's refusal log is empty.
- The canary check reads stdout **and** stderr together, and T10, T11 and T28 use the canary as the
  bad value.
- The anti-vacuity floor is a hard-coded number equal to the case count at authoring time, never
  computed from the cases that ran.

Row numbers T23, T25 and T26 were cut at plan review (a harness self-test the other rows already
cover, and two rows that pinned the removed in-probe fetch and the cut dry run); the gaps are kept
so review comments stay addressable.

## Dependencies & Risks

- **CI token scope (main risk).** Inferred, not measured, until the 2026-12-17 sweep. A 401/403 keeps
  #12911 open with a named cause; recovery is a CTO re-ruling, not a silent failure.
- **#12386 lands before the read.** The honest figure becomes 53.18; V8 says so and blocks the false
  edit, and D7a routes the figure change to the operator.
- **Sentry API shape drift.** Strict type checks turn it into CANNOT ESTABLISH, never a pass.
- **The billing period may not roll on 2026-12-17 exactly.** V5 keeps the probe at NOT YET until it
  does; no clock in the probe.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- The ship-time enrollment hook reads this plan's unfenced text and the PR body. Its trigger regex
  and file are quoted here, fenced, so this file does not itself trip it. Keep that regex's tokens
  out of the unfenced plan, tasks and PR body: if it fires at `gh pr ready`, it demands #12911 be
  enrolled before merge, which contradicts the brief's after-merge order.

  ```text
  hook: .claude/hooks/ship-soak-followthrough-gate.sh (SOAK_RE at :315)
  SOAK_RE='soak|stays? (at )?(~?0|zero)|[0-9]+[- ]day[s]?( post-deploy| soak)|post-deploy (soak|verif|observ)|adopting[[:space:]]*(→|->|to)[[:space:]]*accepted|status[[:space:]]+flip'
  ```

- Never write the retired Sentry vendor env-var name anywhere under `scripts/followthroughs/`, not
  even in a comment or the suite (lint rule 2 is a literal recursive grep).
- The suite must build its git fixture under `git_fixture_env` (`plugins/soleur/test/lib/git-fixture-env.sh`),
  never a hand-rolled env; an inherited `GIT_DIR` in a linked worktree would commit the fixture onto
  the live branch.
- Fixture `reserved` values are JSON floats (`1.0`) on the wire, and jq 1.7+ prints them as `1.0`,
  which bash arithmetic rejects: emit every count as `floor | tostring` and re-check `^[0-9]+$` in
  bash; type checks use `type == "number"`, never `//`.
- The Notes cell of the Sentry row already contains `50.06` in prose; only the anchored Amount
  capture may be compared (T7).
- The post-merge body edit must append, never rewrite, and must leave the directive at column 0
  outside any fence; the directive gate hook does not cover `gh issue edit`, so step 4's parser
  run is the only check.

## Review Amendments (2026-12-01, PR #13297)

Eight-seat review at `448eb41703`; fixes in `e82cfd96ab`. No path exited 0 wrongly at the reviewed
head; the fixes close coverage gaps and false prose.

- **Renewal Date (supersedes the COO assessment's "the API's `renewalDate`" above):** the Sentry row
  records the billing period END as its Renewal Date (`2026-12-16` for 2026-11-17 to 2026-12-16),
  while the API's `renewalDate` is the next day. Message A now prints `period_end`.
- **Closed-set behaviour:** a sweeper PASS close is never re-run (`closed_precheck`); the 14-day
  re-run applies to a human close only. Header, Files-to-Create and Research Insights corrected.
- **Ledger read:** exact ref via `show-ref --verify`, read by SHA; prefix match on the row head.
- **Message B (D9):** a 50.06 already on main gets "restate both", not "do not edit".
- **Period gate:** an unread period start is refused before the NOT YET row (second guard).
- **Suite 299 -> 345:** T19 removed (duplicate of T7); added T37 (seats reserved 0 -> 50.84, exit 5),
  T38 (HTTP 206 -> 3), T39/T40 (origin/main diverged from HEAD both ways), T41 (a tag named
  `refs/remotes/origin/main` is not read), T42 (uptime reserved 2 must PASS), T43 (relative-path run
  as the sweeper launches it), `1e300` in the T10 loop, quoted/indented row-head decoys, a matcher
  self-test, and T24 now reads a pre-gate period before its read fails. A 13-row lead battery over
  the new guards killed every mutant.
- **Merge order with #13154:** that draft also moves `BASELINE_DECLARED_PROBES` 102 -> 103 in
  `plugins/soleur/test/preflight-discoverability-test.test.ts`. Whichever PR merges second sets 104
  (re-measure from G1's "Received N") and keeps both comment blocks; regenerate the TSV headers with
  `python3 scripts/regenerate-shard-manifest.py --incremental --write` instead of hand-merging.
- **Fix round 2 (seven targeted seats at `57dd096c5c`):** the ledger is read as `<sha>^{commit}:path`
  (a ref at a tree is refused, T45); a row cut off after the Amount is malformed (T46); message B
  also names a stale non-50.06 ledger; the FAIL remedy names auto-detected monitors and
  `scripts/sentry-alert-live-fidelity.sh`; NOT YET drops "(?)" when the renewal date is unreadable
  (T44); `check()` gets its own self-test; T36 isolates `billingPeriodEnd`; `10000000000` pins the
  9-digit count bound; suite 345 -> 375. The second period guard stays as untested defence in depth.
