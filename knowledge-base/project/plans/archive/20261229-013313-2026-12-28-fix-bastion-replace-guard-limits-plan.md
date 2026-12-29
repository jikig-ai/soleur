---
title: "fix(bastion): close the replace guard's known limits before the next bastion replace"
type: fix
date: 2026-12-28
slug: fix-bastion-replace-guard-limits
branch: feat-13918-bastion-replace-guard-limits
issue: 13918
refs: [13918, 12868, 14800, 13915, 13894]
closes: []
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# fix(bastion): close the replace guard's known limits before the next bastion replace

Spec lacks valid `lane:` (no spec.md), so it defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-28. **Reviewed by:** architecture-strategist, code-simplicity-reviewer, the CTO agent (two rounds) and test-design-reviewer. The skill's
default (every agent, one per skill and learning) was not run: this is a guard-and-tests change on a loaded host.

**What the reviews changed:**
1. The evidence for "the live connector is web-2's" before a power-off was unsound: it could have accepted the bastion's own connector. The CTO replaced it.
2. An entry with a malformed `conns` counted as live, and a persistent one would have blocked every bastion replace. The first is filtered; for the second, `off` passes.
3. A connector listed twice with one unreadable `run_at` would have been judged on the other entry. Every entry must read.
4. Two boot-verify texts tell the reader to power the bastion off with no web-2 condition. They gain it; the workflow copies follow in #12868 PR 1.
5. One state argument instead of two, fewer overlapping rows, and rows for each hand-over from the judge to the guard.

**Checked by running it:** a prototype of D1 on 15 synthetic census bodies and of the `run_at` rule on 7 gave the planned results. No suite was changed or run to completion.

> **Amended 2026-12-29 (review of #14902).** The review rulings change limits 2 and 5 and the power-off evidence below: two live
> entries that do not show two readable ids refuse, a known id needs a start more than 120 s before the send, a cut connector
> (`is_pending_reconnect`) is not live, and the runbook holds the power-off commands and proofs. Where this plan differs, the
> `-r` rows of the branch's `decision-challenges.md` win.

## Overview

The guard that stops a bastion or web-host replace from removing the only live tunnel connector can today pass in five
situations where it should refuse. This plan closes them, widens the lookback for the bastion's sent id from 48 h to
72 h, and brings the messages, the runbook and the ADR in line. It changes CI-side scripts, their tests and documentation only.

`Ref #13918` (never `Closes`: item 4 and item 6b stay open there). This PR merges before #12868 step 4 PR 1.
Scope is the CTO ruling of 2026-12-28, section "PR G"
(`knowledge-base/project/specs/feat-13918-bastion-replace-guard-limits/cto-ruling-2026-12-28.md`). It is not reopened here.

No byte a live bastion runs changes: `bastion-cloud-init.yml`, `bastion-connector.sh`, `bastion.tf` and everything rendered
into `user_data` stay as they are. No workflow file changes either, and none of the edited paths is in a push-triggered apply's
`paths:` list, so merging runs no apply.

## Research Insights

**How it was researched.** The planner read the guard, its suite, every call site and the #13918 comments directly. The research
agent fan-out was not run: the subject is one library whose files the brief names, and the host was at load 55 to 93. The plan was then
reviewed by three agents (architecture, simplicity, CTO); this text includes their findings and eleven follow-up rulings
(`decision-challenges.md`). A fourth agent checked the revised rows against the suite.

**Premise validation (2026-12-28).** #13918, #12868, #14823 and #14586 are open. #14800 and #14789 are merged, so the runbook is
free to edit. PR #14902 is this branch. PR #14706 edits `scripts/jump-flip-preflight.sh`, its test and
`test-bastion-host-replace-workflow.sh`, in other functions than this plan; PR #14870 edits the preflight test (F7 rows). Whichever
lands second rebases. No ADR rejects any part of this design. ADR-327's connector addendum requires that a bastion whose
connector is dead can still be replaced, which is why limit 1 is not a plain refusal.

**The hole has already been used, harmlessly.** Both real bastion replaces of 2026-12-17 passed through limit 1's branch: run
50142777254 logged `live=1 ids=d2f0c18b bastion_id=none expected=2`, then `PASS — bastion holds no live connector (no sent id; 2
committed holders)`. That was right only because the old server had never run a connector.

**Credentials and calls at each call site** (every path that can judge a bastion target):

| Call site | Form | `HCLOUD_TOKEN` | Hetzner call today |
|---|---|---|---|
| `bastion-host-replace.yml` plan step | `bastion_connector_guard_live bastion <pin>` | in the job environment (credential loader; the job refuses the read-only legacy arm) | the server list is read earlier in the job |
| same file, apply step | `bastion_connector_guard_plan` | same | same |
| same file and `bastion-host-create.yml`, verify and cancel steps | `_bbv_poweroff` -> `_bbv_connector_guard` -> `connector-guard bastion <new id>` in a subprocess | same, inherited | `_bbv_lookup`, just before |
| every other `connector-guard-plan` caller | judges a bastion only if the plan deletes one | present where the loader ran | none; without the token the state is unread, which refuses when no id is known |

So no workflow needs a new secret or permission. `_bbv_servers_doc` (`GET /v1/servers?name=soleur-bastion`) already returns the
whole server object, `status` and `created` included; `created` is parsed the same way in `scripts/lib/git-data-boot-signal-poll.sh`.

**`run_at` in the live Cloudflare answer: supported by records, not re-read today.**
- A live read recorded on 2026-07-17 shows it: "web-2 connector `run_at=2026-07-13T20:10:24Z`, still live"
  (`knowledge-base/project/plans/archive/20261013-041741-2026-07-17-fix-infra-config-delivery-gate-false-green-plan.md`).
- cloudflared's own client for this endpoint reads `run_at` and `conns` on each entry (`cfapi/tunnel.go`, `ActiveClient`).
- The read-only wrapper (`cloudflare-readonly.sh tunnel-connections`) prints `opened_at`, not `run_at`, and no guard run has yet
  reached the branch that prints it. **Unverified today.** Fail-closed: a missing, null or zero-date `run_at` reads as unread, and
  the guard then refuses (`IDENTITY UNKNOWN` or `IDENTITY STALE`) unless Hetzner says the server is off. Ruled enough to merge. D8 makes the
  guard log the value, so the `plan_only` run that precedes the next replace reads it live.
- Cloudflare's API reference calls it "Timestamp of when the tunnel connection was started", and optional. If it is a connection's start and not
  the process's, it can only be later, which refuses more, never less.
- Not measured: whether a healthy answer ever holds an entry without `conns`. With two distinct live connectors nothing changes; with one or
  none the guard refuses unless the bastion is off. `conns: []` still reads as not live.

**Consumers of the 48 h window that the issue comments did not name** (found by grep):
- `scripts/sentry-events-dataset-pins.test.sh` pins the guard's whole query string, `statsPeriod=48h` included. It goes red
  unless it moves with the guard.
- ADR-289's addendum of 2026-12-21 names the 48-hour window and `bastion_no_identity_48h`.
- `scheduled-inngest-health.yml`'s census page text says "no id was sent within 48 h" (left out, see "Left out").

**Learnings applied.** `2026-12-27-i-pinned-the-comparison-and-left-the-clock-read-open.md`: for a guard that compares two readings,
pin each step (the read, the hand-over, the comparison); a stand-in must refuse arguments it does not expect.

**Baseline.** All 15 `test-scripts` and `test-scripts-heavy` shards passed in CI on the base commit 36216b4000. A local run of the gate suite was
cut off by its 300 s limit at load above 50, so no local baseline exists; the suite is recorded at 56 s.

**Property List.**
- P1. With two or more committed holders, a bastion replace or power-off with one live connector and no known bastion id passes only
  when that connector provably is not the bastion's.
- P2. One connector counts as one, however often Cloudflare lists it.
- P3. An answer the guard cannot fully read is never evidence of "no connector" or "no id".
- P4. One lost daily id send never makes the bastion's id read as none.
- P5. A refusal names what to do next, and the advice cannot darken the tunnel.

**Cut List.** Reading `conns[].opened_at` as a fallback for `run_at` (P1 is met by refusing). A retry on the new Hetzner read (a failed
read refuses, and the existing one is deliberately not retried). Any change to the shared classifier (excluded by the ruling).

## Design

All guard edits are in `tests/scripts/lib/bastion-host-replace-gate.sh`.

**D1. One count for both readers (limits 2 and 3).** New `_bhrg_cg_count <code> <body>` prints `<verdict> <n>`:
1. run `classify_connector_census` on the raw body; `census_unavailable` is passed through;
2. keep only the entries whose `conns` is an array (`4`, `"x"` and `{"k":1}` count as live in the shared classifier);
3. count the live ones, and when every id reads (`census_live_client_ids`), use the number of distinct ids;
4. if the count is 0 or 1 and any raw entry had no `conns` array, print `conns_missing -1`.

`bastion_connector_guard` and `_bhrg_cg_judge` both take their count from it, so they cannot disagree. When an id is unreadable the entry
count stands (F8-18 still passes). The plan guard's "two holder deletes" check only asks whether anything is live, so it keeps the
plain classifier. The shared classifier does not change.

**D2. The pinned server's state (limit 1).** New `_bhrg_cg_server_state <pin>` prints one word: `off`, the `created` epoch, or `-` when either field
or the read failed, with one `cause=` line on stderr (`hetzner_read`, `server_unreadable`, or the shared helper's `boot_verify_unloaded` and `mktemp_failed`). It selects the server whose id equals the pin from `_bbv_servers_doc`.
`created` is parsed with jq, not `date`: the suite replaces `date` with a stand-in. The temp-file handling it shares with
`_bhrg_cg_bastion_sid` moves into one helper that prints the server list. `_bhrg_cg_judge` calls it for a bastion target only, after the holders
lock and before the Sentry read, when one connector is live or the count is `conns_missing`. On `off`, or on `conns_missing`, it reads no
Sentry. It logs the state it read, so a refused run's log always shows `off`, the `created` time or `unread`.

**D3. The verdict.** `bastion_connector_guard` gains one optional last argument, `<server-state>`, `-` by default, so an unset caller gets the refusing side:

| Order | Condition | Verdict |
|---|---|---|
| 1 | census unavailable | refuse, `CENSUS UNREADABLE`, as today |
| 2 | `conns_missing`: bastion target and state `off` | PASS: an off server runs no connector |
| 3 | `conns_missing`, anything else | refuse, `CENSUS UNREADABLE` |
| 4 | no live connector, or two or more | PASS, as today |
| 5 | one live, bastion target, state `off` | PASS, whatever the holders count and whether the id is known, none or unread |
| 6 | id unread, holders count unread, or no single readable client id | refuse, as today |
| 7 | no id, one committed holder | PASS (inert), as today |
| 8 | no id, bastion target, `run_at` and `created` both read, `run_at < created` | PASS: the connector started before this server existed |
| 9 | no id, anything else | refuse, `IDENTITY UNKNOWN` |
| 10 | an id is known | as today, with limit 5's comparison |

`run_at` is computed once, before row 8. When the live connector is listed twice, every entry's `run_at` must read, and the latest is used. Today's
filter has `.run_at // empty`, which drops an entry without the field and lets the other one decide: remove the `// empty`.

**D4. The sent id (limits 4 and 6, lookback).** `statsPeriod=72h`. After the `page_full` check, any returned row whose `stage`, `host_name`,
`host_id`, `timestamp` or `detail` is missing or null gives `unread` with `cause=columns_missing`. An empty string counts as present, and a present
`detail` without a well-formed id is still skipped (F8-R4). `page_full` still refuses, with the text below.

**D5. The tie (limit 5).** `ra > bt` becomes `ra >= bt`; the message says the connector "did not start before that send".

**D6. The timer check.** In the suite's `id_timer_check`, `period + delay >= look` becomes `2 * period + delay >= look`: one lost daily send
still leaves an id inside the window (49 h < 72 h). Two in a row do not; the guard then refuses unless D3 row 5 or 8 holds.

**D7. Wording.** Ids stay cut to 8 characters. A text that tells someone to power the bastion off names the web-2 condition first and points to the
runbook paragraph; no text offers `connector-guard bastion <id>` as a hand-run check, because outside a workflow it has no Sentry token.
- `page_full` cause line: 100 or more connector ids in 72 h, so the bastion's connector is most likely restarting in a loop. First confirm that
  web-2's connector is live, then power soleur-bastion off: a **bastion** replace then passes (a web replace does not; the reader does not know the target, so the text says so). `cause=page_full` stays one bare
  word, because the preflight extracts it.
- `IDENTITY UNKNOWN`, bastion target: the live connector may be the bastion's own with its id sends lost; prints `created` and `run_at` (or `unread`).
  Ways out: a second live connector, the bastion's next daily send, or the confirmed power-off. The web-target text changes only to 72 h.
- `CENSUS UNREADABLE`, `conns_missing`: a listed entry has no `conns` array, so whether it is live is unknown. Ways out: a second live connector or, for a bastion target only, the confirmed power-off. If it
  repeats, take it to the owner.
- `BASTION ID UNREAD`: an http_200 cause with a non-zero `client_rc` means the body was cut: re-dispatch (optional item, taken).
- `scripts/lib/bastion-boot-verify.sh`, `refused_connector_guard` (`poweroff_note`, summary, recovery line): name both causes, as its first error line already does. "restore
  web-2's connector first" and "Do NOT power it off until web-2's connector is confirmed live" stay.
- Same file, the two texts that say to power the bastion off at once although the connector guard may not have judged (the failed server lookup in
  `_bbv_poweroff`, and the `failed` summary): first identify this run's server (an id that is not in the pre-apply set), then confirm web-2's connector, then power off; if that
  cannot be confirmed, leave the server running and restore a second connector. The errors printed after the guard passed stay.
- `scripts/jump-flip-preflight.sh`: the header's 48 h and the token `bastion_no_identity_48h` become 72 h and `bastion_no_identity_72h`. Its own strict comparison (row
  R3) stays: both outcomes there are `bad`.
- The guard's F8 header: the 48 h passages are rewritten, not renumbered (one lost send now fits, two in a row do not), and the accepted residuals are listed.

**D8. One log line for `run_at`.** Whenever the census read and any entry is live, the guard prints, before any verdict, each live entry's `run_at` as `<id8>=<epoch|unread>`, with `?` for an unreadable
id. So it also stands above `BASTION ID UNREAD` and `conns_missing` refusals, which send the reader to the runbook's evidence test. The existing measurement line does not change (F8-25 and mutant G4-M7 pin it).

**Accepted residuals** (header and ADR-327): a dead connector still listed under another id, an earlier bastion's included; clock skew between vendors; a one-holder bastion replace with no
id (row 7). **Known false refusal, accepted:** web-2's connector restarted after the bastion was created and the bastion has no id in 72 h.

## Files to Edit

| File | Change |
|---|---|
| `tests/scripts/lib/bastion-host-replace-gate.sh` | D1 to D5, D7, D8 |
| `tests/scripts/test-bastion-host-replace-gate.sh` | the rows and mutants below, D6, `MIN_CASES` |
| `scripts/lib/bastion-boot-verify.sh` | D7 |
| `tests/scripts/test-bastion-boot-verify.sh` | the alert body row; one row each for the recovery line and the two "power off" texts |
| `scripts/jump-flip-preflight.sh` | D7 |
| `scripts/jump-flip-preflight.test.sh` | S1's `['48h']`, S4's token, one `columns_missing` row |
| `scripts/sentry-events-dataset-pins.test.sh` | the guard's row in the manifest: `statsPeriod=72h` |
| `knowledge-base/engineering/operations/runbooks/bastion-host.md` | below |
| `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` | addendum |
| `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` | one dated note in the 2026-12-21 addendum |

**Files to Create:** none (this plan and `tasks.md` aside).

**Runbook edits.**
- "The replace guard (F8)" table. `CENSUS UNREADABLE`: wait and re-dispatch if the cause line says curl retries that cause; 401 or 403 is a credential fault; an entry
  without `conns`, a second live connector or the power-off paragraph. `BASTION ID UNREAD`: `sent_after_census` needs no fix, re-dispatch; `columns_missing`, re-dispatch, and
  if it repeats take it to the owner; `page_full`, the power-off paragraph. `IDENTITY UNKNOWN`: split by target, 72 h. `IDENTITY STALE`: "did not start before that send".
- New paragraph after the table, **"Powering the bastion off to pass the guard"** (the one place that states the remedy; the tables point to it). It is a production act that needs the
  owner's typed go on the exact command. The live connector counts as web-2's only if one of these holds:
  1. its `run_at` or `opened_at` is earlier than the bastion server's Hetzner `created` (the refused run's log prints `run_at` and `created`;
     `cloudflare-readonly.sh tunnel-connections` prints `opened_at`);
  2. its full `client_id` is in the logs of two `connector_census` runs at least 24 h apart, and in both the bastion's latest sent id was a different id that was also live.

  And always: the live id equals no id any `soleur-bastion` server ever sent; a fresh read just before the power-off still shows it live; the jump is on web-1. Never restart the bastion to
  get this evidence. If neither proof holds, do not power off: restore a second connector. If the live id leaves the census after the power-off, power the bastion back on at once.
  The paragraph must give the exact read for the sent ids: `scripts/sentry-issue.sh` cannot do it (it is pinned to the web-platform project). If no documented read covers earlier servers, it
  says that the condition cannot be shown, so no power-off.
- "Not-ready birth": the sentence "If boot-verify could not power the server off" gets the same condition, and the server check. "Cancelled mid-run": both causes.
- "The drain": just before that replace the census must show two distinct live ids, one of them the bastion's latest sent id; otherwise stop and restore web-2's connector. (With the lock at 1, a lone
  bastion connector reads as `ok`, so no page would help.)
- Preflight table: the `page_full` and `bastion_no_identity_72h` rows. The kernel marker's "48 hours" is another window and stays.

## Implementation Phases

Tests first in each phase (`cq-write-failing-tests-before`). One commit per phase. While editing a file, no suite that reads it runs.

1. **Rows red.** Add the F8 rows and stand-ins below; `cglive` must stand in for `_bhrg_cg_server_state` and log the call, and `cg_at` must log each `date` call. Confirm
   that each new row fails on today's guard for its own reason.
2. **Guard.** D1, D2, D3, D5, D8, then D4 with `sentry-events-dataset-pins.test.sh`. Rewrite F8-31. Then the mutants, D6 and `MIN_CASES`.
3. **Boot-verify and preflight wording** with their rows.
4. **Runbook, ADR-327, ADR-289.** Settle first which documented read returns the bastion's sent ids.
5. **Local checks** (contended host, one suite at a time): the gate suite (56 s when idle), boot-verify (13 s), dataset pins (2 s), `shellcheck` on the
   edited scripts, `c4-count-parity`. `scripts/jump-flip-preflight` took 509 s when last measured: run it once, in the background, after its last edit, or
   leave it to CI's required `test` check on the pushed head if the host is still loaded. `test-bastion-host-replace-workflow.sh` stubs this library
   and no workflow changes, so it is CI's.

## Guard Contract

### Guard 1 — the sole-connector verdict

**Property.** With at most one distinct live connector and two or more committed holders, no bastion replace or power-off passes unless the guard has read proof that the target does not hold it.

**Assembly.** The chokepoint is `bastion_connector_guard` (the verdict), fed only by `_bhrg_cg_judge`, which every form uses:
`bastion_connector_guard_live` (plan step), `bastion_connector_guard_plan` (every saved-plan apply) and the `connector-guard` command (boot-verify,
web route). The count enters both through `_bhrg_cg_count`; the server state through `_bhrg_cg_server_state`; the id through `_bhrg_cg_sent_id`.

**Threat model.** Accidental: lost sends, partial vendor answers, later edits. The accepted residuals are listed at the end of "Design".

**Mutation matrix** (S = a mutant in the suite; R = the row asserts it directly, no mutant):

| # | Mutation | Goes red | |
|---|---|---|---|
| 1 | no id, bastion target: pass without proof (today's code) | F8-31 | R |
| 2 | any readable server state counts as `off` | F8-38 | S |
| 3 | `run_at < created` becomes `<=` | F8-38 | S |
| 4 | entries are counted, not distinct ids | F8-L18 | S |
| 5 | the array filter dropped before the distinct count | F8-46b | S |
| 6 | the `conns` check looks only at the first entry (the bad one is second) | F8-44, F8-45 | S |
| 7 | the latest `run_at` is taken over the readable entries only | F8-40b | S |
| 8 | the earliest `run_at` is used | F8-43 | S |
| 9 | `ra >= bt` back to `ra > bt` | F8-47 | S |
| 10 | `off` ignored on `conns_missing`, in the guard or in the judge's hand-over | F8-49 (its `off` case), F8-L21 (its `off` case) | S |
| 11 | `off` accepted on an HTTP failure | F8-50 | S |
| 12 | the judge skips the state, reads it after Sentry, or reads the clock twice (its own dispatch) | F8-L13, L15, L16, L17 (exact call lists) | R |
| 13 | any status but `running` counts as `off`; or the first listed server is read, not the pin's | F8-R16 | S |
| 14 | the bastion-only condition on `off` dropped | F8-49w, F8-52 | R |

**Harness rows.** `F8-H1` (existing) fails every RED row against a neutered guard; its floor rises with the new RED rows. Must-PASS rows that are not the
canonical: F8-18, F8-37, F8-46, F8-49 (`off`), F8-53. `cgmrow` accepts exactly one verdict per row function, so every case that a mutant names is its own function.

### Guard 2 — the sent-id reader

**Property.** `none` is printed only when Sentry returned a complete, fully columned answer for 72 h that holds no well-formed id from this server.

**Assembly.** `_bhrg_cg_sent_id` alone; two consumers, the judge and `jump-flip-preflight.sh` (`_census_sent_id`). The window is one literal, checked
against the timer in `bastion-cloud-init.yml` by `id_timer_check`, and pinned by the dataset-pins suite.

**Threat model.** Accidental. Accepted: two or more consecutive lost daily sends.

**Mutation matrix:**

| # | Mutation | Goes red | |
|---|---|---|---|
| 1 | the column check looks only at the first row, or is dropped | F8-R13 (the bad row is second) | S |
| 2 | one of the five columns left out | F8-R13 (one case per column) | R |
| 3 | `statsPeriod` back to `48h` | F8-R1, F8-T1-M21, dataset pins | R |
| 4 | the timer check back to one period | F8-T1-M21 | R |
| 5 | a lookback equal to the longest gap accepted | F8-T1-M2 (now 24 h: 2 x 24 + 24 = 72) | R |

**Harness rows.** Must-PASS: F8-R4 (a present `detail` without an id is skipped), F8-T1-M8 (a 2 h delay).

## Test Scenarios

New or changed rows in `test-bastion-host-replace-gate.sh`. `T_RUN` is the live connector's start. "One live" means web-2's shape, two holders, no id, bastion target.

| Row | Input | Want |
|---|---|---|
| F8-31 (rewritten) | one live, state unread | RED `IDENTITY UNKNOWN`; the text shows `created` unread, the `run_at`, and the web-2 condition before the power-off |
| F8-37 | one live, created `T_RUN` + 1 | PASS "started before" |
| F8-38 | one live, created equal to `T_RUN` | RED `IDENTITY UNKNOWN` |
| F8-40a (not built as its own row) | one live, created readable, `run_at` `0001-01-01T00:00:00Z` | RED; F8-40b's second row holds it: an early start beside the zero date refuses only if the zero date reads as unread |
| F8-40b | the live connector listed twice: one early `run_at`, the other missing, then the zero date | RED (2 rows) |
| F8-43 | known id, web-2's id listed twice, one start before and one after the bastion's send | RED `IDENTITY STALE` |
| F8-44 | one live entry, then an entry without `conns` | RED `CENSUS UNREADABLE`; the text names the missing `conns` array |
| F8-45 | no live entry: `conns: []`, then `conns: null` | RED `CENSUS UNREADABLE` |
| F8-46 | two distinct live entries and a third without `conns` | PASS "not the only live" |
| F8-46a | one live entry and an entry with `conns: "x"` | RED `CENSUS UNREADABLE` |
| F8-46b | one id listed twice and an entry with `conns: "x"` | RED `CENSUS UNREADABLE` |
| F8-47 | the connector started in the second of the send | RED `IDENTITY STALE` |
| F8-48 | a malformed state argument | RED `argument malformed` |
| F8-49 | `conns_missing`, bastion target: state `off`; created; unread | PASS; RED; RED |
| F8-49w | `conns_missing`, web target, state `off` | RED `CENSUS UNREADABLE`, and no power-off advice |
| F8-50 | HTTP 500, state `off` | RED `CENSUS UNREADABLE` |
| F8-51 | two live connectors, one `run_at` missing | PASS, and the log line shows one epoch and `unread` |
| F8-52 | web-2 target, one live, no id, state `off` | RED `IDENTITY UNKNOWN` |
| F8-53 | bastion target, one live, its own id known, state `off` | PASS |
| F8-L17 | live form, one live, state `off` | PASS; calls `clock\|census\|expected\|state`; no Sentry read; the state is logged |
| F8-L18 | live form, the bastion's id listed twice | RED `SOLE LIVE CONNECTOR`; the identity reads happen |
| F8-L19 | live form, one live, state = a created time after `T_RUN` | PASS (the state reaches the guard) |
| F8-L21 | live form, `conns_missing`, bastion target: state `off`; state unread | PASS; RED. The state is read, Sentry is not |
| F8-L22 | live form, `conns_missing`, bastion target, holders lock unreadable, state `off` | RED `HOLDERS LOCK UNREADABLE`; no state read |
| F8-L23 | live form, `conns_missing`, web-2 target | RED `CENSUS UNREADABLE`; calls `census` only |
| F8-L8, L13, L15, L16 | as today | the call lists gain the state read and hold exactly one `clock`; web-target lists stay as they are |
| F8-R11 | as today (100 rows holding only `stage`) | stderr has `cause=page_full`, the restart loop, web-2 and the power-off |
| F8-R1, F8-R3, F8-T1-M7 | their pinned `48h` text or anchor | `72h`; otherwise F8-T1-M7 fails with "the mutation did not land" |
| F8-R12a | one row whose `detail` is an empty string | `none`: empty counts as present |
| F8-R13 | a complete row, then one with a null column | `unread`, `cause=columns_missing` (one case per column) |
| F8-R16 | `_bhrg_cg_server_state`: running, `stopping`, off, the pin absent beside another server that is `off`, a failed read, `status` missing, `created` missing or malformed | the epoch (running, stopping), `off`, or `-` with its cause |
| F8-N3 sentry | as today | the text also says the body was cut |
| F8-T1-M2 | the timer's delay mutated to 24 h (was 25 h) | caught |
| F8-T1-M21 | the guard's window mutated to 48 h | caught |

**Stand-ins to extend first.**
- `cglive` has no `date` stand-in: add an opt-in clock log and set it for the bastion rows only, so that the web-target lists stay as they are; `cg_at` logs its own `date` calls.
- The state stand-in logs `state $*`, as the `sid` and `sent` ones do, so a wrong or missing pin fails.
- `cgread` drops stderr: keep it in a file, with an optional check, for F8-R11 and F8-R13.
- `cg_census` gives one `run_at` per call and only array `conns`: F8-40b, 43 to 46b, 49 and 51 need hand-written bodies, as `C_NOID` does.
- `cgrow` fails a RED row whose output holds `PASS` in capitals: no refusal text or log line may contain it.

`test-bastion-boot-verify.sh`: the pinned alert body and the recovery line name both causes and still say to restore web-2's connector first; the failed-lookup error and the
`failed` summary name the server check and the web-2 condition before the power-off. Its `MIN_CASES` rises with them. `jump-flip-preflight.test.sh`: S1 `['72h']`, S4 `bastion_no_identity_72h`, and a row whose event has no `detail`:
`unverified`, `cause=columns_missing`.

## Architecture Decision (ADR/C4)

### ADR
ADR-327 gains an addendum dated 2026-12-28 (#13918). It amends "No replace takes the last connector": with one live connector and no sent id a bastion replace passes only when
Hetzner reports the server off or the connector started before the server was created; an off server passes even when an entry has no `conns`; connectors are counted by distinct id;
the window is 72 h. It names the rejected option (a plain refusal) and why, the accepted residuals, and the drain precondition. The mechanics stay in the F8 header. Status: live at merge.
ADR-289's 2026-12-21 addendum gets one dated note: the window is 72 h and the token is `bastion_no_identity_72h`.

### C4 views
No change. Checked in `model.c4`, `views.c4` and `spec.c4`: no new human actor; the systems read (Cloudflare's tunnel, Hetzner's API, Sentry) and the edges
`github -> hetzner`, `github -> sentry`, `github -> cloudflare`, `github -> bastion` and `bastion -> tunnel` are modelled; no store or access relationship changes. The guard already makes the same
Hetzner call on the web route. `c4-count-parity` was green on this branch on 2026-12-28.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing at first, because `app.soleur.ai` does not use the tunnel. But no fix or rollback can ship while `deploy.`,
`ssh.` and `registry.` are dark. A wrong PASS lets a bastion replace, or boot-verify's power-off, remove the host of the only live
connector. A wrong message is as dangerous: advice that leads to a power-off on bad evidence darkens the tunnel. A wrong refusal blocks a needed replace until one of the ways out holds; on the power-off route it leaves an unproven bastion running and files an issue.
**If this leaks, the user's data is exposed via:** no new vector. The new read reuses `_bbv_servers_doc`, whose token travels only on curl's stdin and whose body is never printed; the guard prints `off` or a creation time, and connector start times.

**How long, and who notices first:** a wrong PASS stops `deploy.`, `ssh.` and `registry.` until a connector is back: about 3 minutes when the replace succeeds (2026-12-04), until the next good replace when it does not. Layer 3 (the `connector_census` job, every 15 minutes) pages `under_expected` first; a deploy that is waiting fails in its own run (layer 2). A wrong refusal shows in the dispatch's log and summary at once. A power-off on bad evidence is seen by the deploy dial the runbook orders right after it, and undone by the power-on approved beforehand.

- **Brand-survival threshold:** aggregate pattern

## Domain Review

**Domains relevant:** Engineering

### Engineering
**Status:** reviewed
**Assessment:** the CTO agent's ruling of 2026-12-28 fixes the scope and each design choice (`decision-challenges.md`). No product, legal, finance, marketing, sales, support or
operations surface changes: no user-facing file, no new vendor, no new personal data.

## Observability

```yaml
liveness_signal:
  what: "Sentry stage tunnel_connector in the bastion-identity project, plus the tunnel connector census"
  cadence: "daily (id timer) and every 15 minutes (census)"
  alert_target: "GitHub issue opened by scheduled-inngest-health.yml"
  configured_in: ".github/workflows/scheduled-inngest-health.yml"
error_reporting:
  destination: "GitHub Actions job log; each guard read prints one cause= line, each refusal one ABORT line"
  fail_loud: "the guard refuses, the job fails; on the power-off route an action-required issue is filed"
failure_modes:
  - mode: "the pinned server's state does not read"
    detection: "cause=hetzner_read, server_unreadable, boot_verify_unloaded or mktemp_failed, and an IDENTITY UNKNOWN verdict that prints created as unread"
    alert_route: "workflow run log (layer 6): the failed dispatch or apply job"
  - mode: "Sentry answers without its columns, or with a full page"
    detection: "cause=columns_missing or cause=page_full"
    alert_route: "workflow run log (layer 6): the failed dispatch or apply job; the preflight prints the same cause word"
  - mode: "Cloudflare lists an entry without conns, or an answer without run_at"
    detection: "CENSUS UNREADABLE naming the missing conns, or unread in the run_at log line"
    alert_route: "workflow run log (layer 6): the failed dispatch or apply job"
logs:
  where: "GitHub Actions logs; Sentry bastion-identity"
  retention: "GitHub and Sentry defaults, unchanged"
discoverability_test:
  command: "grep -o -m1 bastion_no_identity_72h scripts/jump-flip-preflight.sh"
  expected_output: "bastion_no_identity_72h"
```

## Open Code-Review Overlap

- #13789 (one Hetzner identity check for the bastion and inngest replace jobs) names `bastion-host-replace-gate.sh`. **Acknowledge:** it concerns the pin and label gate, not the
  connector guard, and needs its own PR. It stays open.

No other open code-review issue names an edited file.

## Left out

#13918 stays open and tracks these. At ship, one comment there lists them.

- **From "Tests and messages, no hurry":** the state read the id-timer check accepts (`> $D || :`) and the inverted probe `if` (their subject is the bastion's own template and `bastion.test.sh`);
  naming the ten suites in `test-all-affected.test.sh` row tg6 and the stale "six" comments; the affected-test edges for the replace-gate suite (`scripts/lib/test-affected-paths.sh`, which this PR does not otherwise
  edit and #14870 does); `kernel-currency.test.sh`'s time budget (the web route gains no read here). Taken: the second clock read in the judge, and the cut-body text.
- **Workflow texts, due in #12868 PR 1 (before the next replace):** the copies of "Power it off in the Hetzner console now" and of the "sole live connector" cause in `bastion-host-replace.yml` and
  `bastion-host-create.yml` (cancel alerts, summaries, the failed-load error), with the two texts `test-bastion-host-replace-workflow.sh` pins. This PR edits no workflow.
- **The census page in `scheduled-inngest-health.yml`** tells its reader that no id "within 48 h" means the bastion's connector is the missing one, and then to replace the bastion. One lost send can reach 49 h, so it can
  name the wrong host. The strengthened guard refuses that replace; the text itself needs its own fix.
- **Out of scope by the brief:** origins and the start rule (#12868 PR 1), connector metrics, sandbox directives, #14823, #14586.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "72 h lookback" | D4, D6, D7, dataset pins | mapped |
| 2 | "replace-guard limits 1 to 5 from the #13918 comment of 2026-12-27 23:28 UTC" | D1 to D5 | mapped |
| 3 | "a clearer message for limit 6" | D7 message text, F8-R11 | mapped |
| 4 | "matching wording in the bastion-host.md runbook, scripts/lib/bastion-boot-verify.sh and scripts/jump-flip-preflight.sh" | D7, runbook edits | mapped |
| 5 | "tests for each" | Test Scenarios, Guard Contract | mapped |
| 6 | "Take an item only if it touches a file this PR already edits and stays small" | the second clock read, the cut-body text | mapped |
| 7 | "List what you leave out." | Left out | mapped |
| 8 | "Confirm which credentials and calls already exist at each call site, and that the live Cloudflare connections answer carries run_at." | Research Insights, D8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| The guard library and its suite (D1 to D7) | asks 1, 2, 3, 5, 6 | asked |
| Boot-verify, preflight, runbook and their suites (D7) | asks 4, 5 | asked |
| The `run_at` log line (D8) | — | inferred — justification: CTO ruling "run_at not re-read live before the merge"; it makes the unread live value visible at the `plan_only` run before the next replace |
| The array filter, the power-off evidence, the two boot-verify "power off" texts, the drain precondition | — | inferred — justification: CTO rulings on the power-off evidence, one committed holder, a non-array conns and the boot-verify texts; without them the new remedy texts could darken the tunnel |
| `sentry-events-dataset-pins.test.sh` | — | inferred — justification: it pins the guard's query string, so the 72 h change turns it red |
| ADR-327 addendum, ADR-289 note | — | inferred — justification: the plan skill's ADR gate; both ADRs state the rule and the token this PR changes |

### Split Assessment

- Subsystems touched: 3 — `tests`, `scripts`, `knowledge-base`
- Planned files: 10 | Estimated changed lines: 550
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge
- [x] AC1. `bash tests/scripts/test-bastion-host-replace-gate.sh` ends in `PASS`, holds every row in Test Scenarios, and its `MIN_CASES` floor is raised to the measured count.
- [x] AC2. Every matrix row marked S is a mutant in the suite and goes red for its own reason; every row marked R names a test row that asserts it directly.
- [x] AC3. `bash tests/scripts/test-bastion-boot-verify.sh` and `bash scripts/sentry-events-dataset-pins.test.sh` pass.
- [x] AC4. `scripts/jump-flip-preflight` passes, locally or in CI's required `test` check on the pushed head.
- [x] AC5. `git grep -nE 'statsPeriod=48h|bastion_no_identity_48h' -- tests/scripts scripts knowledge-base/engineering/operations` returns only the F8-T1-M21 mutant (and `scripts/followthroughs/` and `lint-followthrough-varq-ban.test.sh`, which are other reads); no prose in the guard, the preflight header or the runbook's F8 and preflight tables still says 48 h for the connector id.
- [x] AC6. `git diff --name-only origin/main...HEAD` lists no file under `apps/` or `.github/`, and not `scripts/tunnel-connector-census.sh`.
- [x] AC7. Every guard, boot-verify and runbook text that tells the reader to power off a bastion the connector guard has not passed names the web-2 condition first. The errors printed after the guard passed are exempt.
- [x] AC8. ADR-327 and ADR-289 carry the dated texts, and `c4-count-parity` is green.
- [ ] AC9. The PR body says `Ref #13918` and holds no closing keyword for it. (Checked on the live PR after this file is archived.)

### Post-merge
- [ ] AC10. One comment on #13918 lists what landed and what was left out. No dispatch and no apply belong to this PR. The next bastion dispatch is #12868's, with the owner's typed go on the exact command.

## Risks

- **A new refusal blocks a needed replace.** The ways out are in the message and the runbook, and a second live connector or a confirmed power-off needs no sent id in the guard.
- **`run_at` is absent from today's live answer.** Then limit 1 passes only on `off`, and `IDENTITY STALE` refuses as it does today. Safe. The next `plan_only` run logs it (D8); if it prints `unread`,
  record that on #13918. It does not block a replace with two live connectors.
- **Merge order with #14706 and #14870.** Edits are in different functions; the later one rebases and reruns the preflight suite.
- **The workflow files keep the unconditional "power it off" text until #12868 PR 1.** No replace runs before that PR, and it is listed on #13918.
- **Precedent.** The state read follows `_bhrg_cg_bastion_sid` (same `_bbv_servers_doc` call, temp file, cause line, no retry); the `created` parse follows `git_data_server_created_epoch`, with jq in place of `date`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or a placeholder fails deepen-plan Phase 4.6.
- `cgmrow` and `cg_tree` need exactly one occurrence of each anchor. The new helper must not repeat `  if [[ "$n" -ge 2 ]]; then` (G4-M6 and a control use it), and G4-M8's anchor moves with `>=`.
- G4-M1 anchors on `if [[ "$v" == census_unavailable || ! "$n" =~ ^[0-9]+$ ]]; then`, which would also refuse `conns_missing -1` before `off` is looked at: handle `conns_missing` above that line, leave the line unchanged and do not repeat it.
- `F8-R11` sends 100 rows that hold only `stage`: `page_full` must be checked before the columns.
- `census_live_client_ids` returns 1 for one unreadable id; the count then stays the entry count and never becomes 0.
- `_bhrg_cg_judge` tests `n == 1` today. `conns_missing -1` needs its own branch there, for a bastion target only.
- jq: `max | floor` on an empty list is an error, which must end as unread; check each entry before `max`.
