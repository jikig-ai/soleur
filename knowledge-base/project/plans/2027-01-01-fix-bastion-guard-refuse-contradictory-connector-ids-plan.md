---
title: "fix(infra): the bastion host-replace guard must refuse contradictory connector-id events"
date: 2027-01-01
slug: fix-bastion-guard-refuse-contradictory-connector-ids
branch: feat-one-shot-14331-f12-bastion-gate
issue: 14331
type: bug
lane: single-domain
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

Spec lacks valid `lane:` because this branch has no spec.md. Set to `single-domain` from the file list: two shell libraries,
their suites, two runbooks, one ADR, all engineering.

## Overview

The replace guard for tunnel connectors (F8, `tests/scripts/lib/bastion-host-replace-gate.sh`) trusts the newest
connector-id event in the `bastion-identity` Sentry project. Anyone who holds that project's DSN can add an event, and one
false event turns a refusal into a pass: the approved replace would then remove the only live tunnel connector, and `deploy.`,
`ssh.` and `registry.` would go dark.

This change makes the guard compare the events with each other and refuse when they contradict. It works because a DSN holder
can add events but cannot remove genuine ones. The design is the CTO ruling F12 of 2026-12-31
(`knowledge-base/project/specs/feat-one-shot-14331-f12-bastion-gate/cto-ruling-f12-2026-12-31.md`); this plan does not reopen it.
While planning, two reviewers found a third way in that the ruling does not name; the CTO ruled on 2027-01-01 that closing it
belongs here (`decision-challenges.md` in the same folder).

The PR moves, rotates and destroys no credential and no state. PR text uses `Ref #14331` and `Ref #10390`, never `Closes`.

## Enhancement Summary

**Deepened on:** 2027-01-01, by the CTO agent (two rounds), a simplicity, an architecture, a security and a test-design reviewer.

1. A third forgery was found and closed: one false event for a bastion server that never sent an id (check A).
2. A start after the census, and an entry that may list the live connector, now refuse; each has a row and a mutant.
3. No refusal for contradicting events names a host to replace, and the sibling texts no longer say the opposite.
4. The residual in ADR-327 is stated per route, in the CTO's words.
5. Three redundant rows were cut, and one CONTROL line that would have failed the suite was corrected.

Gates: User-Brand Impact, Observability, Guard Contract (lint and reading), Scope Check, token shapes: pass. Not triggered: wireframe,
encryption posture, task design, downtime (the change takes nothing offline), network outage (`ssh.` is a tunnel name here, not a
symptom).

## Research Insights

### Premise Validation

- #14331 and #10390 are open (read 2027-01-01). #15026 is open and edits the same two documents.
- The CTO ruling file exists and matches the public summary (issuecomment-8255604350).
- The forgeries reproduce on `main`: the six forged rows drafted below fail against the unchanged gate (rc=0, a pass), and the
  three genuine rows pass.
- Collision check: done by the caller; nobody else works on the gate file.

### The six questions, answered from source

**a. Order of the branches.** In `_bhrg_cg_judge` the sent id is read first (`bid`, `bt`). Then an unreadable clock
(`cause=clock_unread`) or a send at or after the census (`cause=sent_after_census`) turns `bid` into `unread`. Then comes the
90-day question, today only for `bid == none` on a web target.

- Case 1 joins that same 90-day branch, after those two checks. So it is asked only for a bastion target whose `bid` is a full
  id that differs from the live one, never for `none`, `unread` or an `off` server (an off server skips the whole block).
- `seen` refuses at once with its own text (see "The refusal text" below). `none` leaves everything as it was, including the
  margin check with its `IDENTITY STALE` refusal. Anything else sets `bid=unread`, which refuses.
- Case 2 comes after that branch, so it covers both ways a live id is taken for the bastion's: the 72 h id and the 90-day
  `seen`.
- In case 2 an unreadable `run_at`, or an entry that may list the live connector (`?`), never reaches Sentry: the judge names
  `cause=start_or_created_unread` and the guard refuses as `BASTION ID UNREAD`. The same holds for an unreadable `created`. This is a
  new refusal for a web target whose live connector is the bastion's while another entry shows no id; a re-dispatch clears it, and
  Phase 3 documents it. An event of another id whose time does not parse makes the projection fail, which is also
  `unread`. The latest sent time `bt` (`-` when unreadable) is not used in case 2 at all: every row's own time is judged.

**b. Which read supplies the different id.** A new helper, `_bhrg_cg_sent_other <server id> <live id> <start epoch>`, with its
own 90-day page. `_bhrg_cg_sent_id` cannot do it: it returns only the newest id, its 72 h page is empty by construction on the
90-day path, and its output is parsed by `scripts/lib/bastion-boot-verify.sh` and `scripts/jump-flip-preflight.sh`, so it must
not change.

- The query leaves out the live id (`!detail:"*<id>*"`) and starts at the connector's start plus the margin (`timestamp:>...`).
  So the bastion's daily re-sends of one id, up to 90 in the window, never fill the page.
- Every condition is checked again on the returned rows, and all rows are looked at, not the newest one.
- A full page (100 rows) that holds no other id answers `unread`, so the guard refuses, as `_bhrg_cg_sent_ever` does today. A
  full page that does hold one refuses as a contradiction.
- Both query terms were checked live, read-only, on 2027-01-01 (18 events in 90 days, three servers). The negation returned 0
  rows for the current server and 15 across all servers; `timestamp:>` cut the page as expected; a malformed date answers
  HTTP 400, which reads as `unread`.

**c. The genuine cases still pass.** Three end-to-end rows (F4, F5, F6), drafted and green in a scratch copy: a bastion restart judged for a
bastion replace; a bastion restart with one old send still in flight (77 s) judged for a web-2 replace; and 106 sends of one
live id over 85 days judged for a web-2 replace.

**d. The plan-guard path.** `bastion_connector_guard_plan` calls the same `_bhrg_cg_judge` with the same clock and census, so it
is covered without a further edit. Two rows run a forgery through it, one per target.

**e. Other callers and stubs** (`git grep`):

| Place | Use | Effect |
|---|---|---|
| `scripts/lib/bastion-boot-verify.sh` | `sent-id` (output parsed) and `connector-guard bastion <id>` before a power-off | `sent-id` unchanged. The power-off guard gets case 1: it can only refuse more, which leaves the host running. Its advice text changes (Design 6) |
| `scripts/jump-flip-preflight.sh` and its test | `_bhrg_cg_sent_id`, one request counted | Unchanged |
| `tests/scripts/test-bastion-host-replace-workflow.sh`, `test-bastion-boot-verify.sh` | Replace the whole guard with a stand-in | Unchanged, but for the advice text that `test-bastion-boot-verify.sh` pins (Design 6) |
| `.github/workflows/*` (7 files) | `connector-guard`, `connector-guard-plan` | Unchanged interface |
| `tests/scripts/test-bastion-host-replace-gate.sh` | Stubs each helper in `cglive` | Needs a stub for the new helper |

No other file stubs these helpers.

**f. What a merge starts.** Measured by matching the changed paths against every `on.push` filter:

- **No apply, no deploy, no image build.** `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`,
  `apply-sentry-infra.yml`, `infra-validation.yml` and `version-bump-and-release.yml` do not match.
- These run on every push to `main`, whatever the path: `ci.yml`, `codeql-main-alert-gate.yml`, `jump-drain-keeper.yml`,
  `merge-bypass-audit.yml`, `secret-scan.yml`, `skill-security-scan-corpus.yml`, `skill-security-scan-postmerge.yml`,
  `tenant-integration.yml`, `vendor-pin-verify.yml`.
- `web-platform-release.yml` also starts when CI completes on `main` (`workflow_run`). Its `resolve-target` job skips the deploy
  for a commit whose diff touches no deployable path, so nothing ships. `post-merge-monitor.yml` starts the same way and skips any
  commit that is not a `[bot-fix]`.
- `scripts/lib/bastion-boot-verify.sh` is in no `paths` filter either (the `scripts/lib` entries name other files).
- **This holds only while the PR touches nothing under `apps/web-platform/infra/**`.** See "The time budget" below.

### The third forgery: a bastion server that never sent an id (check A)

The bastion was just replaced and its connector never started. web-2's connector is the only live one. Today one forged event with
the current server's id passes a web-2 replace (reproduced with the real judge and stubbed readers). No genuine event contradicts
it, so case 2 cannot see it. But a connector cannot be older than the server it runs on, and a DSN holder can forge neither
Cloudflare's `run_at` nor Hetzner's `created`. So the guard refuses when the live connector started before the current bastion server
was created. `_bhrg_cg_bastion_sid` already reads that server, so this costs no request. The bastion target has `created` too: there
the refusal stays a refusal, but no longer calls the connector the bastion's.

A start at or after the census (a wrong clock) would put case 2's cut-off behind every send and read as "none". It is unread.

### Finding beyond the brief: which start counts

Cloudflare can list one connector in two entries with two `run_at` values. The existing guard takes the latest, because for a
bastion target a later start is the refusing side. In case 2 it is the other way round: a later start moves the cut-off later and
can hide a contradiction. So case 2 takes the **earliest** start, and an entry that did not read counts as unread.

### The refusal text (CTO ruling 2027-01-01)

The first draft let case 1 fall into the existing `SOLE LIVE CONNECTOR` refusal. That text says "Bring web-2's connector up first
(apply_target=web-host-replace ...)". In the accepted residual (web-2's connector restarted after the bastion's last genuine send)
that web-2 replace would pass the guard and take the tunnel down. So every contradiction shares one refusal that names no host to
replace, warns against restarting the live connector, and names the one exit no forger can affect: two live connectors pass without
any Sentry read. The plain `SOLE LIVE CONNECTOR` refusal for a bastion target can rest on a forged event too (the residual), so it
gains a condition before its web-2 advice.

### F8-L26, settled

The prototype's verdict change came from the stubs, not from the rule. `cglive` did not replace the new helper, so the real one
ran without `SENTRY_ACTIONS_RO_TOKEN`, answered `unread`, and the guard refused (`cause=SENTRY_ACTIONS_RO_TOKEN_unbound` in the
output). The row describes a genuine case, so its verdict stays **PASS**. It gains one call in its expected list,
`other $PIN $CID_B $T_RUN`. The forged twin of the row is the new F8-F3, which refuses.

### The time budget

`apps/web-platform/infra/kernel-currency.test.sh` budgets a web replace at four reads of 80 s per guard run and a bastion replace
at three, two runs each. After this change a web run makes at most five reads and a bastion run four. The budget counts the
Hetzner read as 80 s, but it is one attempt of at most 20 s. The true worst cases:

| Job | Per run | Budgeted | Job total | Limit |
|---|---|---|---|---|
| `web_host_replace` | 4 x 80 + 20 = 340 s | 320 s | 2970 s | 3000 s |
| `bastion_host_replace` | 3 x 80 + 20 = 260 s | 240 s | 3470 s | 3660 s |

Both fit. Two further paths run the guard (CTO, 2027-01-01): `_bbv_poweroff` runs it once more on a replaced bastion that did not
become ready. That path skips the 300 s connector check, so it ends at about 3430 s and fits. After a cancelled run, up to 260 s of
the 5 minutes GitHub gives a cancelled job can go to the guard; an interrupted guard leaves the host running, which is the safe side.

Correcting the test's operands means editing a file under `apps/web-platform/infra/**`, which starts
`apply-web-platform-infra.yml` and `web-platform-release.yml` on merge. This PR therefore leaves the file alone and states the
numbers in the gate's header and the PR body. The correct operands (`2 * (4 * 80 + 20)` for web, `2 * (3 * 80 + 20)` for the
bastion) go onto PR C's list on #14331, because PR C edits that root anyway.

### Property List

1. A bastion replace is refused when the one live connector was ever announced by the pinned bastion server, whatever its newest
   event says.
2. A web host replace never passes on "the live connector is the bastion's" while the same server's events, or its age, contradict
   that.
3. A read that fails, is cut or is full refuses, and so do times that cannot be ordered.
4. Every genuine restart, and a long run of daily sends of one id, still passes.
5. The reader of a refusal learns which contradiction was seen and what to do.

### Cut List

- A second 90-day helper for case 1 → property 1 → `_bhrg_cg_sent_ever` already answers it.
- A new argument on `bastion_connector_guard` → property 2 → the judge already refuses by itself for the holders lock.
- Extending `_bhrg_cg_sent_id`'s output → property 2 → two other scripts parse it.
- A second Hetzner read for `created` → property 2 → the server document already holds it, and it would break the web budget.
- A new census field, a signature on the id, a key move → rejected in the ruling.

### Applicable learnings

- `knowledge-base/project/learnings/2026-12-29-the-runbook-check-read-an-error-body-as-zero-rows.md`: a Sentry read must fail
  closed on error bodies. The new helper uses `_bhrg_cg_id_page`, which already does.
- `knowledge-base/project/learnings/2026-12-26-my-gate-trusted-a-log-reader-without-asking-what-it-leaves-out.md`: know the page
  limit and the window of a reader.
- `knowledge-base/project/learnings/2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`: the call site of a new read
  needs its own mutant (G4-M51, G4-M52).
- `knowledge-base/project/learnings/test-failures/2026-12-12-double-quoted-dollar-hyphen-and-optional-arg-gnu-flags-in-guard-sweeps.md`:
  `test-jump-holder-gate.sh` reads `bastion-host.md`, so run it after the runbook edit.

## Research Reconciliation: brief vs. codebase

| Brief | Reality | Plan response |
|---|---|---|
| "update the rows that pin the number of Sentry reads" | Exactly eight change: F8-L15, F8-L26, F8-L13-M1, F8-N1 (both), F8-N4, F8-N-M3 (both). Four CONTROL calls on the `ok` network run pin the count too. F8-R10 changes for the server read's new output | Phase 2 lists each new value |
| "each edited line can break a mutant anchor" | With the design below no existing anchor breaks (G4-M1 to M50 all land) | Keep the exact strings listed under Sharp Edges |
| "One extra Sentry read, only at one live connector" (ruling) | True. On the 90-day path it is the third Sentry read | Counted in the time budget |
| "The design is settled" | It misses a bastion server that never sent an id | Check A, by the CTO ruling of 2027-01-01 |
| "refuse if the same server sent a different id more than the margin after the live connector's `run_at`" | `run_at` can be listed twice | Use the earliest |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. `app.soleur.ai` does not use this tunnel. The operator sees a
  refused replace, or, in the other direction, releases and SSH that stop until a connector is back.
- **If this leaks, the user's data is exposed via:** no path. The change reads event ids and times and prints eight characters of
  an id. It handles no user data.
- **Brand-survival threshold:** none
- threshold: none, reason: the guard only decides whether an approved infrastructure replace may run, and it holds no user data
  and sits on no user request path.

## Design

All in `tests/scripts/lib/bastion-host-replace-gate.sh`. The code below is the tested draft.

**1. The server read also returns the creation time** (web target; one document, no extra read):

```bash
_bhrg_cg_bastion_sid() {
  local target="${1:-}" pin="${2-}" doc n id born m="bastion_connector_guard_live: the soleur-bastion server read failed"
  if [[ "$target" == bastion ]]; then echo "$pin"; return 0; fi
  doc="$(_bhrg_cg_servers)" || { echo unread; return 1; }
  n="$(jq '.servers | length' <<<"$doc" 2>/dev/null)" || n=""
  id="$(jq -r '.servers[0].id // empty | tostring' <<<"$doc" 2>/dev/null)" || id=""
  if [[ "$n" == 0 ]]; then echo none; return 0; fi
  if [[ "$n" == 1 ]] && (LC_ALL=C; [[ "$id" =~ ^[1-9][0-9]{0,11}$ ]]); then
    born="$(jq -r '.servers[0].created | sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor | tostring' <<<"$doc" 2>/dev/null)" || born=""
    [[ "$born" =~ ^[1-9][0-9]{0,11}$ ]] || born=-
    echo "$id $born"; return 0
  fi
  echo "${m} cause=servers_${n:-unparsed}" >&2; echo unread; return 1
}
```

In `_bhrg_cg_judge`, the call becomes `read -r sid born <<<"$(_bhrg_cg_bastion_sid "$target" "$pin")"`, the test after it becomes
`if [[ "$sid" == unread || -z "$sid" ]]; then bid=unread`, and the `local` line gains `other first born` and loses `rc`.

**2. New helper**, after `_bhrg_cg_sent_ever`:

```bash
# _bhrg_cg_sent_other <server-id> <live-id> <start-epoch>: `<id> <epoch>`, the newest id other than <live-id> that this server
# sent more than _BHRG_SEND_MARGIN after <start-epoch>, `none` when it sent none such in 90 days, or `unread` and 1 (F12). It
# looks at every row, never at the newest one alone: a forged newest event would hide the genuine one below it. The query leaves
# the live id's own daily sends out, so they never fill the page; every condition is checked again on the rows it returned.
_bhrg_cg_sent_other() {
  local sid="${1:-}" live="${2:-}" ra="${3:-}" cut page out m="bastion_connector_guard_live: the 90-day contradiction read failed"
  if [[ ! "$live" =~ $_BHRG_UUID_RE ]]; then echo "${m} cause=live_id_malformed" >&2; echo unread; return 1; fi
  cut=$((ra + _BHRG_SEND_MARGIN))
  page="$(_bhrg_cg_id_page "$sid" "&statsPeriod=90d" "!detail:\"*${live}*\" timestamp:>$(jq -rn --argjson t "$cut" '$t | strftime("%Y-%m-%dT%H:%M:%S")')")" || { echo unread; return 1; }
  out="$(jq -r --arg sid "$sid" --arg live "$live" --argjson cut "$cut" '
    def other: [.data[] | select(.stage == "tunnel_connector" and .host_name == "soleur-bastion" and (.host_id | tostring) == $sid) | {id: (.detail | tostring | capture("(^|[^A-Za-z0-9_])connector_id=(?<id>[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})($|[^0-9a-zA-Z-])")? | .id), t: .timestamp}
        | select(.id != $live) | .t |= (sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor) | select(.t > $cut)] | max_by(.t);
    (.data | length) as $n | other as $o
    | if $o then "\($o.id) \($o.t)" elif $n >= 100 then "full" else "none" end' <<<"$page" 2>/dev/null)" || out=""
  if [[ "$out" == none ]]; then echo none; return 0; fi
  if [[ "${out%% *}" =~ $_BHRG_UUID_RE && "${out#* }" =~ ^[1-9][0-9]{0,11}$ ]]; then echo "$out"; return 0; fi
  echo "${m} cause=$([[ "$out" == full ]] && echo page_full || echo event_projection_failed)" >&2; echo unread; return 1
}
```

**3. The one refusal for contradicting events**, above `_bhrg_cg_judge`:

```bash
# _bhrg_cg_contradicted <g> <what> [<so what>]: the refusal for events that contradict each other (F12). It names no host to replace: the live
# connector may be either host's, and a web host replace could pass on it (ADR-327, the accepted residual).
_bhrg_cg_contradicted() {
  _bhrg_cg_abort "$1" "IDENTITY CONTRADICTED: ${2}. ${3:-An event is forged or the census lists a dead connector, so whose the one live connector is stays unknown.} Replace neither host, and do not restart the live connector to clear this. Re-dispatch after 10 minutes, and if it repeats, once the census shows two live connectors: the guard then needs no event. Otherwise take it to the owner (bastion-host.md 'When every route refuses')."
}
```

**4. `_bhrg_cg_judge`**, from the 90-day question to the end of the block. Case 1 is the second way into the 90-day branch and the
`seen)` arm; check A and case 2 are the block after it:

```bash
      # (#13918 V-4) No id in 72 h: is the one live connector one this bastion server ever named? The header has the rule.
      # (F12) A bastion target whose latest sent id is not the live one: was the live id ever sent? One forged event is then no proof.
      live="$(_bhrg_cg_live_ids "$body")" || live=""
      [[ "$live" =~ $_BHRG_UUID_RE ]] || live=""  # no one full id: the guard refuses by itself
      if [[ -n "$live" ]] && { [[ "$bid" == none && "$target" != bastion && "$exp" -ge 2 ]] || [[ "$target" == bastion && "$bid" =~ $_BHRG_UUID_RE && "$bid" != "$live" ]]; }; then
        case "$(_bhrg_cg_sent_ever "$sid" "$live")" in
          seen) if [[ "$target" == bastion ]]; then
                  _bhrg_cg_contradicted "$g" "this bastion server sent the live connector's id (${live:0:8}) within 90 days, but its latest sent id is another one (${bid:0:8}, sent ${bt})"; return 1
                fi
                bid="$live"; echo "bastion_connector_guard_live: soleur-bastion (server ${sid}) sent the live connector's id (${live:0:8}) within 90 days, so that connector is taken for the bastion's unless another event contradicts it" ;;
          none) ;;
          *) bid=unread ;;
        esac
      fi
      # (F12) The events say the live connector is the bastion's. It is not when it started before this bastion server existed:
      # no event can forge either time. A web target passes on that claim, so it also refuses when the same server sent another id
      # after that start. The EARLIEST start is the refusing side here; an entry that did not read, or that may list the live
      # connector (`?`), sorts first. A bastion target refuses anyway: here it only learns not to blame the bastion.
      if [[ -n "$live" && "$bid" == "$live" ]]; then
        [[ "$target" != bastion ]] || born="$st"
        other=none first="$(_bhrg_cg_starts "$(cat -- "$body" 2>/dev/null)" | awk -v c="$live" '$1 == c { print $2 } $1 == "?" { print "unread" }' | sort -n | sed -n 1p)"
        if [[ ! "$first" =~ ^[1-9][0-9]{0,11}$ || ! "$born" =~ ^[1-9][0-9]{0,11}$ ]]; then
          [[ "$target" == bastion ]] || { other=unread; echo "bastion_connector_guard_live: the live connector's start (${first:-unread}) or the creation of server ${sid} (${born:--}) did not read, so they cannot be ordered cause=start_or_created_unread" >&2; }
        elif (( first < born )); then
          _bhrg_cg_contradicted "$g" "the live connector's id (${live:0:8}) was sent as the bastion's, but that connector started (${first}) before the current bastion server was created (${born})" "That event is forged or a clock is wrong, and the live connector is not this bastion server's."
          return 1
        elif [[ "$target" != bastion ]]; then
          if (( first >= t0 )); then
            echo "bastion_connector_guard_live: the live connector started at ${first}, not before the census read at ${t0}, so no later send can be told apart cause=start_after_census" >&2; other=unread
          else other="$(_bhrg_cg_sent_other "$sid" "$live" "$first")" || other=unread; fi
        fi
        if [[ "$other" == unread ]]; then bid=unread bt=-
        elif [[ "$other" != none ]]; then
          _bhrg_cg_contradicted "$g" "the live connector's id (${live:0:8}) was sent as the bastion's, but the same bastion server sent another id (${other:0:8}, sent ${other#* }) more than ${_BHRG_SEND_MARGIN} s after that connector started"
          return 1
        fi
      fi
```

`sort -n` puts the word `unread` before every epoch, so one unread start wins.

**5. Two texts in `bastion_connector_guard`.** `BASTION ID UNREAD` adds "the live connector's start, or the server's creation" to its
causes. `SOLE LIVE CONNECTOR` for a bastion target adds, before its web-2 advice: "The events name this connector as the bastion's.
If web-2's connector may be running, replace neither host and take it to the owner. Otherwise bring web-2's connector up first (...".

**6. `scripts/lib/bastion-boot-verify.sh`**, arm `*/refused_connector_guard)`: append "On IDENTITY CONTRADICTED, replace neither host."
to `route` and to `recovery`. Append only: `tests/scripts/test-bastion-boot-verify.sh` pins the older text, and its exact alert-body
row ("... then replace. Close when handled.") gains the sentence.

## Implementation Phases

### Phase 1: the rows first (RED)

In `tests/scripts/test-bastion-host-replace-gate.sh`:

1. `cglive`: stub `_bhrg_cg_sent_other` (log `other $*`, answer `${CG_OTHER:-none}`, rc `${CG_OTHER_RC:-0}`) and name the two
   variables in the comment above it. `cgread`: pass `${CG_START:+"$CG_START"}` after `CG_LIVE`.
2. New judge rows after F8-L33, each as a `r_f8l<n>` function so that the mutants can call it:

   | Row | Setup | Want |
   |---|---|---|
   | F8-L34 | bastion target, another id is the latest, `ever` = seen | refuses, `IDENTITY CONTRADICTED` |
   | F8-L35 | the same, `ever` = unread | refuses, `BASTION ID UNREAD` |
   | F8-L36 | web target, live id = latest id, `other` = an id | refuses, `IDENTITY CONTRADICTED` |
   | F8-L37 | the same, `other` = unread | refuses, `BASTION ID UNREAD` |
   | F8-L38 | web target, the live id listed twice, the later start first | passes, and the earliest start is what is asked about |
   | F8-L39 | one start missing; L40: another entry may list the live connector; L41: `created` unread | refuses, `BASTION ID UNREAD`, `cause=start_or_created_unread`, nothing more is asked |
   | F8-L42 | the live connector started one second before the server was created | refuses, `IDENTITY CONTRADICTED` |
   | F8-L43 | a start after the census | refuses, `cause=start_after_census` |
   | F8-L44 | started in the second the server was created | passes |
   | F8-L45 | bastion target, its id live, the connector older than the pinned server | refuses, "not this bastion server's" |

   L34 and L36 run with one committed holder, so that neither new branch can come to depend on two. `cglive`'s server stub answers
   `<id> <creation>` for a web target (`CG_BORN`, by default an hour before the live start), so the older rows stay as they are.
   F8-R10 gains the creation time and the `-` form.

3. New reader rows F8-R19 after F8-R17 (helper `cgother`, ten rows): another id after the start (and the exact query terms in the
   URL); the live id newest with two others below it (the newer one is named); another id at exactly 120 s (none) and at 121 s
   (found); another server's id; another stage or host name; a full page; an unparsable time; HTTP 500; a partial live id.
4. New end-to-end rows F8-F1 to F8-F10 (helper `cgsim`): the real judge and the real Sentry readers against a small Sentry stand-in
   that applies the query it is sent (server, period, both detail terms, `timestamp:>`) to a list of `<server> <id> <epoch>` lines,
   newest 100 first, and refuses a query it does not understand.

   | Row | Story | Want |
   |---|---|---|
   | F8-F1 | forged: the bastion holds the only connector, a newer false id hides its own; bastion replace | refuses, `IDENTITY CONTRADICTED` |
   | F8-F2 | forged: web-2 holds it, a false event names it as the bastion's; web-2 replace | refuses, `IDENTITY CONTRADICTED` |
   | F8-F3 | forged on the 90-day path: no id in 72 h, an older false event; web-2 replace | refuses, `IDENTITY CONTRADICTED` |
   | F8-F4 | genuine: the bastion restarted and was cut, web-2's connector is older; bastion replace | passes |
   | F8-F5 | genuine: the bastion restarted, one old send arrives 77 s later; web-2 replace | passes |
   | F8-F6 | genuine: 106 sends of one live id in 85 days; web-2 replace | passes |
   | F8-F9 | forged: a new bastion never sent an id, one false event names web-2's older connector; web-2 replace | refuses, `IDENTITY CONTRADICTED` |
   | F8-F10 | genuine: the bastion holds the only connector; bastion replace | refuses, `SOLE LIVE CONNECTOR`, with the new condition first |
   | F8-F7, F8-F8 | the first two forgeries through `bastion_connector_guard_plan` | refuse |

   Four `say` rows. F1, F2 and F9: the whole tail from "Replace neither host" to "take it to the owner" as one string, the other id
   with its time (or the start), and neither `host-replace` nor `Bring`. F10: the condition stands before the web-2 command.
5. Two `control` lines for `cgsim` (wrong verdict, wrong message), because every helper that owns a verdict must be shown to reject.
6. Run the new rows against the unchanged gate: F1, F2, F3, F7, F8 and F9 must fail with rc=0, and F4 to F6 must pass.
7. In `tests/scripts/test-bastion-boot-verify.sh`: the alert body and the recovery line hold "On IDENTITY CONTRADICTED, replace neither host."

### Phase 2: the gate (GREEN)

1. Apply the design above.
2. Update the pinned counts. No other existing row changes:

   | Row | Old | New |
   |---|---|---|
   | F8-L26 | `...\|ever $PIN $CID_B` | adds `\|other $PIN $CID_B $T_RUN`; verdict stays PASS |
   | F8-L15 and the signature inside F8-L13-M1 | calls end at `sent $PIN` | add `\|ever $PIN $CID_W` (an optional fifth argument of `cg_at`) |
   | F8-R10 | the web route prints the id | prints `<id> <creation>`, `-` when unreadable |
   | F8-N1 census | `census=2 sentry=1` | `census=2 sentry=2` |
   | F8-N1 sentry | `census=1 sentry=2` | `census=1 sentry=3` |
   | F8-N4 and its label | `census=1 sentry=1`, "exactly one request each" | `census=1 sentry=2`, "one request per read" |
   | F8-N-M3 census / sentry | `sentry=1` / `sentry=3` | `sentry=2` / `sentry=6` |
   | CONTROL `cgnet` and `cgnetm` lines on the run `ok` | `sentry=1`; "a request too many" `sentry=2` | `sentry=2`; `sentry=3` |

   "A request too many" must become `sentry=3`: two requests are now the right answer, so the old line would accept the run and the
   suite would exit 1. The fifth line (`census=9 sentry=9`) stays.
3. Add the mutants of the Guard Contract below (G4-M51 to G4-M68).
4. Raise `MIN_CASES` by the rows added: 529 to 583 (12 judge, 10 reader, 10 end-to-end, 4 text, 18 mutant rows), and date the
   reason in its comment as the earlier ones are. Use the count the suite prints, not this number, if they differ.

### Phase 3: the texts

1. **Gate, F8 header and comments** (`# ── F8 (#12867 C-a, Guard 4)`):
   - the sentence "read from the infra-only Sentry project that no client bundle carries": add that the DSN is not secret (the
     Tier-A Sentry tokens can read it), so no single event is trusted (F12);
   - "A known id": a bastion target's other id passes only when the server never sent the live id in 90 days;
   - "A web host target with no id in 72 h (V-4)": replace "It is never asked for a bastion target, nor when another id was sent in
     72 h" with who is asked now (a bastion target with another latest id, a web target with no id);
   - a new bullet for check A and case 2: the rules, the earliest start, the full page, a start after the census, and the residual
     with a pointer to ADR-327;
   - the `bastion_connector_guard_live` paragraph and the `_bhrg_cg_judge` comment: the reads, at most five on a web target and four
     on a bastion target, at most 340 s and 260 s;
   - the `_bhrg_cg_bastion_sid` comment: its second word; the `_bhrg_cg_id_page` comment: who can forge an event.
2. **`knowledge-base/engineering/operations/runbooks/bastion-host.md`**, all below "Which connector is the bastion's", so far from
   #15026's hunk at line 705:
   - one sentence there: the DSN is not secret, so the guard compares the events;
   - verdict table: a new `IDENTITY CONTRADICTED` row after `IDENTITY STALE` (either target; what the two events are; replace
     neither host, do not restart the live connector, re-dispatch once the census shows two live connectors, otherwise the owner); in
     `BASTION ID UNREAD`, `start_or_created_unread` and `start_after_census` (re-dispatch) and `page_full` on a
     90-day read (take it to the owner); in the 72 h `page_full` text there and at the preflight row, name forged events next to the
     restart loop; in the `?` paragraph, name the web replace too;
   - "Restoring web-2's connector": add the new refusal to the list and "and sent no other id after it started" to the proof;
   - "If any condition is missing": replace "`live rows` above 0 means that a bastion sent the live id: the live connector is then the
     bastion's, and web-2's is the one to restore" with "`live rows` above 0 proves nothing by itself, since an event can be forged:
     replace neither host, see 'When every route refuses'";
   - "When every route refuses": add the new verdict, and say that a forged live id also makes the power-off check print `NOT SHOWN`.
     That closes the power-off and the owner's trial, so what is left is a second live connector or the owner. Repeat the warning
     against restarting the live connector.
3. **ADR-327**: a short addendum directly after the one of 2026-12-28 (#13918), not at the end of the file, where #15026 appends. It
   records the rulings of 2026-12-31 and 2027-01-01 and the three rules; supersedes by name the two sentences of the 2026-12-29 (#12868)
   addendum that trust one event ("its id comes from the infra-only identity project", "If it did, the live connector is the
   bastion's"); adds the web replace to "Accepted false refusals"; and says that a forger can make the guard refuse, for up to 90
   days for a bastion target, which delays a replace and causes no outage. It states the residual in the CTO's words, accepted until
   2027-03-13, owner `deruelle`, and says that this extends the list of 2026-12-31:

   > Accepted residuals, at exactly one live connector:
   > - **Web host replace:** web-2's connector started after the current bastion server was created, and Sentry holds no genuine id
   >   from that server sent more than 120 s after that start and within 90 days (web-2's connector restarted after the last genuine
   >   send, the sends were lost, or the bastion's connector never ran). One forged event then passes the replace.
   > - **Bastion replace:** the live connector is the bastion's, but none of its sends of that id arrived. One forged event with
   >   another id then passes the replace.
   > - **Either:** someone holds a token that can delete Sentry events.
4. **`knowledge-base/engineering/operations/runbooks/web-host-replace.md`**, row "Connector guard": add "On `IDENTITY CONTRADICTED`,
   replace neither host."

### Phase 4: check

Every run with `export PU_TIERB=0`, each bounded with `timeout` and its output with `tail`:

- `tests/scripts/test-bastion-host-replace-gate.sh` (about 70 s on an idle CI machine, several minutes on a loaded one: run it in the
  background);
- `tests/scripts/test-bastion-boot-verify.sh`, `tests/scripts/test-bastion-host-replace-workflow.sh`,
  `tests/scripts/test-jump-holder-gate.sh` (reads `bastion-host.md`), `scripts/jump-flip-preflight.test.sh`,
  `scripts/sentry-events-dataset-pins.test.sh`, `scripts/tunnel-connector-census.test.sh`;
- `apps/web-platform/infra/kernel-currency.test.sh` (unchanged, its budget rows must stay green);
- `shellcheck` on the gate, and the markdown lint on the two documents;
- CI's required `test` check on the pushed head is the gate of record.

## Files to Edit

- `tests/scripts/lib/bastion-host-replace-gate.sh`
- `tests/scripts/test-bastion-host-replace-gate.sh`
- `scripts/lib/bastion-boot-verify.sh` (one sentence, twice)
- `tests/scripts/test-bastion-boot-verify.sh` (the pinned text)
- `knowledge-base/engineering/operations/runbooks/web-host-replace.md` (one sentence)
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`

## Files to Create

None.

## Open Code-Review Overlap

One open code-review issue names these files: #13789 (one Hetzner identity check for the bastion and inngest replace jobs).
Acknowledge: it concerns the Hetzner identity read, not the connector guard, and stays open.

## Guard Contract

### Guard 1 — the connector guard judges the events against each other

**Property.** With exactly one live connector, no replace passes on a sent-id event that another event of the same bastion server,
or the age of that server, contradicts.

**Assembly.** One chokepoint: `_bhrg_cg_judge`. Both entry points reach it (`bastion_connector_guard_live` and, for each deleted
host, `bastion_connector_guard_plan`), and every workflow reaches one of those two. Inside it, three passes rest on a sent id: the
bastion target's "started before its last send"; the web target's 72 h id; the web target's 90-day `seen`. Each now has its
cross-check. The passes that rest on no event (recovery, zero live, two or more live, server off, started before the server was
created, one committed holder) are out of the property.

**Threat model.** Deliberate evasion by a holder of the identity DSN who can add events and cannot delete any, and who can forge
neither Cloudflare's `run_at` nor Hetzner's `created`. Accepted by the CTO rulings of 2026-12-31 and 2027-01-01 until 2027-03-13
(owner `deruelle`, tracked on #14331): the three residuals quoted in Phase 3, step 3. A forger can also make the guard refuse; that
is a delay, not an outage.

**Mutation matrix:**

| # | Mutation | Killed by | Expected |
|---|---|---|---|
| G4-M51 | the bastion arm of the 90-day question removed (own dispatch, case 1) | F8-L34, L35, F1, F7 | RED |
| G4-M52 | the contradiction never asked about (own dispatch, case 2) | F8-L36, L37, F2, F3, F8 | RED |
| G4-M53 | a contradiction found but not refused | F8-L36, F2, F3 | RED |
| G4-M54 | a failed or impossible contradiction check taken as none | F8-L37, L39, L41 | RED |
| G4-M55 | the latest start used instead of the earliest | F8-L38, L39 | RED |
| G4-M56 | only the newest row looked at (a second member after a compliant first) | F8-R19 (live id newest) | RED |
| G4-M57 | the 120 s margin dropped | F8-R19 (120 s), F5 | RED |
| G4-M58 | the live id's own sends counted as another id | F8-R19 (live id newest) | RED |
| G4-M59 | another server's id counted | F8-R19 (old server) | RED |
| G4-M60 | a full page taken as no other id | F8-R19 (full page) | RED |
| G4-M61 | an entry that may list the live connector passed over | F8-L40 | RED |
| G4-M62 | the live id not left out of the query | F8-R19 (URL), F6 | RED |
| G4-M63 | 72 h instead of 90 days | F8-R19 (URL), F3 | RED |
| G4-M64 | case 1 told as the bastion's sole connector (the text that names a web-2 replace) | F8-L34, F1 | RED |
| G4-M65 | a connector older than the bastion server taken for the bastion's | F8-L42, L45, F9 | RED |
| G4-M66 | a start after the census taken at its word | F8-L43 | RED |
| G4-M67 | another stage or host name counted | F8-R19 (stage or host) | RED |
| G4-M68 | an unread start or creation passed over | F8-L39, L40, L41 | RED |
| G4-M45 (exists) | a failed 90-day read taken as never sent | F8-L28; add L35 | RED |

**Harness rows.** The stand-in Sentry rejects a query it does not understand, so a changed query turns the must-PASS rows F4 to F6
red instead of silently returning everything. Must-PASS inputs that differ from the canonical: F4, F5, F6, L26, L38. `cgmrow`
already requires today's-shape row F8-1 to keep passing on every mutant. Two CONTROL lines show that `cgsim` can reject.

**Anchor.** `MIN_CASES` is a floor in the same file as the rows. Outside the commit stands CI's required `test` check plus review of
the row list; the plan does not claim more.

All of this was drafted and run in a scratch copy on 2027-01-01: the 268 rows of the F8 part that ran (with the new mutants, G4-M43 to M46
and the changed CONTROL lines) are green, all 67 mutant anchors land exactly once, and the six forged end-to-end rows are red on the
unchanged gate (it passes them, rc=0). Not run: the full suite, the older mutants against the final draft, and the
`bastion-boot-verify.sh` change.

## Observability

```yaml
liveness_signal:
  what: "the guard's own lines in the run log of each replace or apply job: one `bastion_connector_guard...: PASS` or `ABORT —` line per judged host"
  cadence: "every dispatch that deletes the bastion or a web host"
  alert_target: "the dispatching person, through the red job"
  configured_in: "tests/scripts/lib/bastion-host-replace-gate.sh, called by 7 workflows"
error_reporting:
  destination: "GitHub Actions run log; the job fails (layer: CI run log)"
  fail_loud: true
failure_modes:
  - mode: "the contradiction read fails or is full, or the start and the creation cannot be ordered"
    detection: "`bastion_connector_guard_live: the 90-day contradiction read failed cause=<word>`, `cause=start_or_created_unread` or `cause=start_after_census`, and `BASTION ID UNREAD`"
    alert_route: "red job"
  - mode: "the events contradict each other"
    detection: "`IDENTITY CONTRADICTED` with both short ids and the epoch of the other send (both targets)"
    alert_route: "red job, then the owner, as the message says"
logs:
  where: "GitHub Actions run logs"
  retention: "the repository's Actions retention"
discoverability_test:
  command: "bash tests/scripts/lib/bastion-host-replace-gate.sh connector-guard web-x -"
  expected_output: "ABORT"
```

The command's path holds `tests/`, which looks like a suite. It is the guard itself, refusing a malformed target before any read:
0.12 s and no network (measured 2027-01-01).

No soak and no time-gated close: the acceptance of the residual ends on 2027-03-13, and #14331 tracks it.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 in this PR (Phase 3, step 3). The ruling tightens the trust placed in the identity events; it reverses nothing.

### C4 views

No C4 change. Checked against `model.c4`, `views.c4` and `spec.c4`: the guard runs in GitHub Actions and already reads Cloudflare,
Hetzner and Sentry; the bastion, the tunnel and Sentry are modeled; no actor, system, store or access relationship is new, and the
added request goes to the same Sentry endpoint with the same token. `plugins/soleur/test/c4-count-parity.test.sh` passes
(2027-01-01), and no count it holds moves.

### Sequencing

None: the rule is live at merge.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "bastion target, one live connector whose id differs from the bastion's latest sent id: call the existing _bhrg_cg_sent_ever for the live id" | Design, case 1; Phase 2 step 1 | mapped |
| 2 | "web target, live id judged to be the bastion's (including the 90-day path): refuse if the same bastion server sent a DIFFERENT id more than _BHRG_SEND_MARGIN after the live connector's run_at" | Design, helper and case 2 | mapped |
| 3 | "case 2 gets its own refusal message" | Design, `IDENTITY CONTRADICTED`; case 1 shares it by the CTO ruling of 2027-01-01 | mapped |
| 4 | "add red rows for both forgeries plus the two genuine-restart controls" | Phase 1 steps 2 to 4 | mapped |
| 5 | "update the rows that pin the number of Sentry reads" | Phase 2 step 2 | mapped |
| 6 | "settle row F8-L26 explicitly" | "F8-L26, settled"; Phase 2 step 2 | mapped |
| 7 | "update the gate's F8 header, the verdict table and related text in knowledge-base/engineering/operations/runbooks/bastion-host.md, and add the residual (accepted until 2027-03-13, owner deruelle) to ADR-327" | Phase 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `tests/scripts/lib/bastion-host-replace-gate.sh` | asks 1 to 3, 7 | asked |
| `tests/scripts/test-bastion-host-replace-gate.sh` | asks 4 to 6 | asked |
| `bastion-host.md`, ADR-327 | ask 7 | asked |
| check A (`run_at` before `created`) and the start-after-census rule | — | inferred — justification: without them one forged event still passes a web-2 replace; CTO ruling 2027-01-01 |
| `scripts/lib/bastion-boot-verify.sh`, its test, `web-host-replace.md` | — | inferred — justification: they print or state the opposite instruction right after the new refusal; CTO ruling 2027-01-01 |
| `_bhrg_cg_sent_other` | "the read must look at all sent ids of that server in its window, not only the newest" | asked |
| the earliest start in case 2 | "an unreadable run_at ... lands on the refusing side in case 2" | inferred — justification: the same reasoning applied to a start listed twice |
| plan-form rows F7, F8 | "the plan-guard path ... gets the same protection" | asked |
| mutants G4-M51 to M68, two controls | — | inferred — justification: the suite's own rule is that every guard arm has a mutant and every verdict helper a control |

### Split Assessment

- Subsystems touched: 3 — `tests/scripts`, `scripts/lib`, `knowledge-base/engineering`
- Planned files: 7 | Estimated changed lines: about 400
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

Out of scope, and owned by PR C of #14331: `apps/web-platform/infra/sentry/connector-identity.tf`,
`scripts/encryption-posture-ledger.json`, `r2-soleur-account.tf`, the ADR-320 gate.

To record on #14331 when this merges (one comment, no new issue): the correct operands for `kernel-currency.test.sh`; the text
`ID_TXT` in `scheduled-inngest-health.yml` and the "Residual" comment in `bastion-boot-verify.sh`, which trust the latest id; and the
sound but wider pass the CTO left out (a bastion target whose live connector is older than the pinned server could pass). The
review added: the power-off texts in `bastion-host-replace.yml` and `bastion-host-create.yml` ("then replace" without the
condition), `scripts/jump-flip-preflight.sh`, which trusts one event, and the missing start in the rule 1 and 2 refusals.

## Acceptance Criteria

- [x] The forgeries refuse: F8-F1, F2, F3, F7, F8 and F9 pass on the new gate and fail on `origin/main`'s gate.
- [x] F8-F4, F5 and F6 (genuine restarts, 106 sends of one id) pass on both gates.
- [x] `tests/scripts/test-bastion-host-replace-gate.sh` ends `PASS`, with `MIN_CASES` raised to the count it prints.
- [x] No `IDENTITY CONTRADICTED` text names a host to replace (three `say` rows), and the bastion's `SOLE LIVE CONNECTOR` text
      holds its condition before the web-2 command.
- [x] `_bhrg_cg_judge` makes no second Hetzner request on a web target (F8-N rows: request counts).
- [x] F8-L26 still wants a PASS, and its expected calls end in `other $PIN $CID_B $T_RUN`.
- [x] G4-M1 to G4-M50 still land and are still caught; G4-M51 to G4-M74 are caught.
- [x] `_bhrg_cg_sent_id` is byte-identical to `origin/main`'s (the 72 h reader that two other scripts parse).
- [x] `git diff --name-only origin/main...HEAD` lists only the seven files above, this feature's `plans/` and `specs/` files and the
      files the pipeline writes (learnings, `knowledge-base/INDEX.md`), and nothing under `apps/web-platform/infra/`, `plugins/soleur/` or `.github/`.
- [x] The gate's header, the runbook's verdict table and ADR-327 all name `IDENTITY CONTRADICTED` or its rule, and ADR-327 holds the
      residuals in the words of Phase 3 with `2027-03-13` and `deruelle`.
- [x] The PR body uses `Ref #14331` and `Ref #10390`, holds no `Closes`, and states the time-budget numbers and the stale wording in
      `kernel-currency.test.sh`.
- [x] No workflow was dispatched; no credential or state moved.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruling F12 (2026-12-31) settles the design. The implementation forks found while planning went to the CTO
agent; the answers are in `knowledge-base/project/specs/feat-one-shot-14331-f12-bastion-gate/decision-challenges.md`. No product,
legal, marketing, sales, finance, operations or support implication: no user-facing surface, no personal data, no cost.

GDPR gate: skipped. No schema, auth flow, route or personal data is touched.

## Sharp Edges

- **Mutant anchors.** Each must occur exactly once in the gate. Do not repeat these strings in new code:
  `seen)` with ten leading spaces and one trailing, `*) bid=unread ;;` with ten leading spaces, `if any(.data[];`,
  `elif (.data | length) >= 100 then "full"`, `connector_id=" + $live + "`, `"$bid" == none && "$target" != bastion &&`,
  `$1 == "?" { bad = 1 }`, `if ($2 == "unread") bad = 1`, `(( ra + _BHRG_SEND_MARGIN >= bt ))`, `&statsPeriod=72h`.
- `F8-T1` reads `_bhrg_cg_sent_id`'s body and wants exactly one `statsPeriod` in it. The 90-day reads stay in their own functions.
- The guard's own comparison keeps the latest start; only case 2 uses the earliest. Do not merge the two.
- The suite replaces `date`, so the cut-off is formatted with `jq`.
- The runbook edit must add no line shaped like an apply or a dispatch: `test-jump-holder-gate.sh` reads that file.
- Do not edit `apps/web-platform/infra/kernel-currency.test.sh` here, however small: the path starts a production apply.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
