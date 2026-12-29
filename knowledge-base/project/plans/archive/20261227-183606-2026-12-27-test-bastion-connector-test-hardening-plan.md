---
title: "test: bastion connector test hardening (#13918)"
type: test
date: 2026-12-27
slug: test-bastion-connector-test-hardening
branch: feat-one-shot-13918-bastion-connector-test-hardening
issue: 13918
refs: [13918, 9421, 12867, 12868, 13894, 14586]
closes: []
priority: p3
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# test: bastion connector test hardening (#13918)

Spec lacks valid `lane:` (no spec.md), so it defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-27. **Reviewers:** test-design and code-simplicity, plus one batched CTO ruling. The full agent and skill
fan-out was not run: the brief asked for a modest number on a loaded host, and this is test hardening in one subsystem.

What the reviews changed:

1. One mutation listed as red would have stayed green. Removing the guard's `.data` check is masked by the next check on a cut body.
   Only a `{"data":{}}` body shows it, and there the mutant answers `none`, which is the unsafe answer. That row was added.
2. The claim behind item 3 was too broad. `main` already catches two of the three original mutants. Joining the origins without a
   space passes every check on `main` and breaks the probe, so that is the case the new row exists for.
3. About twenty planned mutants that repeated existing checks were cut from this plan (none was ever in the code). The holders-lock rows no longer re-test the Bash reader.
4. `glob:*.sh` matches only files in the repository root. The census suite's edges are now written per directory.
5. "No third reader of the holders lock" was false: `scripts/jump-flip-preflight.sh` has its own, already strict.

## Overview

#13918 lists nine test and wording gaps around the bastion's tunnel connector. The issue assumed the connector was
rendered off. That is stale: `17e35e35a1` turned it on, and it has been live since 2026-12-17. No later commit closed any
of the nine items in full, so each was checked again against `main`.

This PR does seven items in full (1, 2, 3, 5, 7, 8, 9) and the test half of item 6. Item 4 and the new sandbox directives
of item 6 change bytes the live bastion runs, so they go to a comment on #13918. Item 3 is the one #12868 (step 4) waits for.

**No edit in this PR changes bytes a live bastion would run on its next replace.** The only production code that changes is
CI-side: a bounded retry on the replace guard's two reads. #13918 stays open, because the comment carries the rest.

**Merging does have a production effect.** It does not touch the bastion, but any file under `apps/web-platform/**` makes the
merge redeploy the web app and run the routine infrastructure apply. See `## Operator Holds` and `## Merge Effects`.

## Item Table

| # | Item | State on `main` | Disposition | Live bytes? |
|---|---|---|---|---|
| 1 | id timer vs the guard's 48 h lookback | Not pinned. Timer is `OnCalendar=daily` + `RandomizedDelaySec=1h`; the guard reads `statsPeriod=48h` | **In this PR** | No |
| 2 | Sender/reader stage parity | Not pinned. Both sides hold their own literal `tunnel_connector` | **In this PR** | No |
| 3 | Probe/lock parity (C1) | Not pinned. C1 checks the substring `why=unreachable`; no row runs `probe` on the rendered nft | **In this PR** (required before #12868) | No |
| 4 | Port 20241 metrics in the after-read | Not built. The after-read it gated passed without it (activation record `9c3e394ccb`, 2026-12-18) | **Deferred to a #13918 comment** (CTO) | Would be: `bastion-connector.sh` |
| 5 | tftest lock regex | Still `(?m)…([0-9]+)$` | **In this PR** | No |
| 6a | Unit hardening: pin what exists | `soleur-cloudflared.service` already has four directives, since `81bd5adf8a`; no row pins them | **In this PR** | No |
| 6b | Unit hardening: new directives, id unit | None on `bastion-connector-id.service` | **Deferred to a #13918 comment** (CTO) | Would be: `bastion-cloud-init.yml` |
| 7 | Gate-suite instrument | No `control` row for `cgread`; F8-24 duplicates F8-9 | **In this PR**; F8-23 is kept, it is not redundant | No |
| 8a | `under_expected` throttle comment | Wording is wrong: every 15-minute run also posts a "Still" comment | **In this PR** | No |
| 8b | The guard's read retries | One attempt per read | **In this PR** | No (CI-side) |
| 8c | Holder-swap `_SUITE_BOUNDS` | The map is shrink-only (policy P1, 2026-12-17; enforced by `suite-bounds-ratchet.test.sh` since `3f57f6a882`, 2026-12-18) | **Already done**, closed by policy: no entry may be added, the 360 s default applies | No |
| 8d | Rehearsal wave comment | Stale in three places (one in `infra-validation.yml`). Real: 13 rows, 14 boots (B2 boots twice), waves of 4, 4 and 5 | **In this PR** | No |
| 8e | PATH host-dependence | The `not_installed` row fails on a machine with a real `cloudflared` in `/usr/bin` | **In this PR** | No |
| 9 | Guard 2 caller sweep | No row. The issue names three callers; `main` has a fourth, `tests/scripts/lib/web1-mgmt-failover-gate.sh`, through the strict wrapper | **In this PR**, with four files | No |

## Research Insights

**Premise Validation.** #13918, #12867, #12868, #9421, #14586 are open. #13894 is merged. Stale premises: "C-a renders the
connector off" (it is on), "they land with C-b's PR" (C-b shipped without them), "F8-23 is redundant" (it is the only row that kills guard mutation G4-M2),
"three callers" (there are four), and item 4's "per hostname" (see `## Deferred Comment`). Overlap: #14706 touches none of
these files; #14789, #14796 and #14788 are left alone.

**Property List**

1. The guard can always find a connector id sent within its lookback while the timer runs on schedule.
2. The stage the host sends is the stage the guard reads.
3. The probe dials exactly the origins in `bastion-connector-origins.lock`, no fewer and no more.
4. The holders lock is read as one strict value by every reader.
5. The connector unit keeps the sandboxing it has.
6. A broken gate-suite helper cannot report success, and one transient error on the census or Sentry read does not refuse a replace (the Hetzner read is not retried).
7. A new caller of the census classifier is noticed.
8. The suites give the same verdict on any host.

**Cut List**

- `_SUITE_BOUNDS` entry: the shrink-only ratchet already owns that map.
- A row for the wave comment: wording only, and `WAVES` is already checked by the suite.
- A new script or suite file: every row fits an existing suite that CI already runs.
- Folding F8-23: it is the only row that kills guard mutation G4-M2.

**Measured during planning** (scratch copies only)

- *Probe on the real render:* prints `ok`, dials equal the lock's three lines, one handshake on the `:9443` line.
- *Origin row split into two rules:* the probe still prints `ok`, with only two dials. `bastion-lint.py egress` already rejects this render.
- *The script's `s/ \. /:/g` made non-global:* the probe still prints `ok`, with garbled dials. `bastion-connector.test.sh` already rejects this script.
- *Elements joined without a space:* `why=no_tls_origin`, one garbled dial. The egress lint **passes** this render, so on `main` only a text pin on `bastion.tf` stands against it, and the connector would not start after the next replace.
- *Lock reader:* today's expression returns 2 for `02`, for a duplicated line and for a trailing junk line. The new one errors on all three.
- *Sender to reader:* the real `id` mode's event, fed to the real reader, returns the same id. Renaming the sent stage returns `none`.
- *Retry:* 503 then 200 gives a pass in two requests. Persistent 503 (three requests), 401 (one request) and a 200 with a cut body all still refuse. `--retry-all-errors` would retry the cut body.
- *Size:* stored user_data is about 29,790 of 32,768 bytes, unchanged by this PR.

**Conventions that apply**

- Floors go up with the reason in the comment (ADR-193). Set each from a measured run, never by adding up.
- `cq-assert-anchor-not-bare-token`; `cq-test-fixtures-synthesized-only`.
- `web-hosts-generic.test.sh` counts literal web-1 IPs against `IP_CEIL`
  (`knowledge-base/project/learnings/infrastructure/2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md`). New
  rows and mutants must derive origins from the lock, never spell an address.
- `knowledge-base/project/learnings/workflow-patterns/2026-11-27-a-guard-that-restates-the-literal-it-verifies-cannot-catch-its-drift.md`:
  rows 1 to 3 read both real sides instead of restating a literal.
- `knowledge-base/project/learnings/workflow-patterns/2026-12-02-an-elif-floor-is-not-a-constructible-vacuity-mutant.md`:
  leave the floor blocks' shape alone.

**Not run:** community-registry discovery and external best-practice research. No new stack or capability is involved, and the
host was at load ~50. The one external fact used, cloudflared's metric labels, was read from its source at `master`; the
pinned version was not checked.

## Research Reconciliation — Spec vs. Codebase

| Issue claim | Reality | Plan response |
|---|---|---|
| Connector is rendered off, nothing changes a live host | On since 2026-12-17; `user_data` is not in `ignore_changes`, so a byte change plans a replace | Every live-byte edit is deferred |
| Today a template edit that parses fewer origins stays green | Partly. The lint and the script's own suite each check one side; an edit that keeps the set but changes its spacing passes both | G3 runs the real script on the real render |
| F8-23 and F8-24 are redundant | F8-24 equals F8-9. F8-23 passes `expected=2` and `r_f823` kills G4-M2 | Fold F8-24 only |
| Three callers of the classifier | Four files, one through `connector_census_strict_from_lock` | Sweep covers all entry points |
| `/metrics` gives requests and errors per hostname | `cloudflared_tunnel_total_requests` and `_request_errors` have no labels | Corrected design in the comment |
| Holder-swap suite needs a bound | Map is shrink-only | Closed by policy |

## Operator Holds

- Hold: Operator-authorizes: merge PR #14800 (`gh pr merge 14800 --squash --auto`), which redeploys the current web app to production and runs the routine infrastructure apply; it does not replace the bastion

## Merge Effects

What the merge starts, and what it does not:

- **Web app release and deploy.** `web-platform-release.yml` filters on `apps/web-platform/` with no exclusion for `infra/`.
  It restarts the app the usual way, so work in flight may be interrupted, as on any release.
  Precedent: `4d15b96048` changed only `infra/` files there, and run 52046572319 ran `migrate`, `deploy` and `verify-peer-deploy`.
- **The routine apply.** `apply-web-platform-infra.yml` triggers on `apps/web-platform/infra/**`. It targets no bastion server
  address. Runs 52068351369 and 52046151530 show "No changes" in both stages.
- **Nothing else in production.** The other push-triggered workflows are the usual checks, which run on any merge.
- **No bastion replace.** That needs a `workflow_dispatch` with `apply_target=bastion-host-replace`, a pinned server id and `confirm`.
- **No new drift.** The 2026-12-27 06:02 UTC drift report on #10835 shows no bastion change, and this PR adds none.

Do not add `[skip-web-platform-apply]`: it does not stop the release, and it breaks the post-merge-apply item of
`scripts/jump-flip-preflight.sh` until the next apply (CTO).

## Implementation Phases

Write each new row first, watch its mutants go red, then make it green. Commit after each phase.

### Phase 1 — Item 3, probe/lock parity

**File `apps/web-platform/infra/bastion.test.sh`**, after the `cn_row` rows, inside the terraform-required region:

- Extract `/etc/soleur/bastion-nftables.conf` from `$WORK/on.raw` with yaml. Exactly one entry, else a harness error.
- Run the real `bastion-connector.sh probe` through its `BCN_TEST=1` seam, with `BCN_NFT` = the extracted file and `BCN_CA=$WORK/wtls-ca.pem`.
  Also set `BCN_BIN`, `BCN_ENV` and `BCN_IID`: the script reads all of them under `set -u`.
- Fake `cloudflared` exits 0. Fake `setpriv` accepts only the script's two exact call shapes and exits 64 on any other argv. It
  records `dial <ip:port>`, or `tls <connect> <CAfile> <verify_ip>`.
- `probe_ok`: rc 0, output exactly `ok`, dial list equal to the lock's data lines in order, TLS list equal in content and order to
  the `:9443` lines. Floors: at least one lock line and one `:9443` line, each failing with its own message, because the probe has its
  own refusals for those cases.
- Comment: the template input `ORIGIN_ELEMS` comes from the same lock, so this row proves template and probe parsing. The
  tftest row owns lock against `bastion.tf`.

Rows: `connector on: the probe dials exactly the origins lock` (PASS), plus the G3 mutants.

**File `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`:**

- New predicate mode `warning_is <stage> <detail>`: one event of that stage, a warning, detail **equal** to the argument. No
  whitespace stripping: `_emit` already deletes the newline. Add it to the mode tuple beside `warning`, which stays for `why=fetch`.
- `C1_PROBE_WANT="why=unreachable <lock data lines, space separated>"`. Harness error if there is no data line or the string is
  over 200 bytes, because `_emit` cuts there.
- `assert_C1` uses `warning_is … tunnel_connector_probe "$C1_PROBE_WANT"`. Row count stays 7.
- Self-test rows beside the existing `predicate must-PASS/must-RED` rows: one PASS and four RED (missing origin, extra trailing
  origin, reordered, trailing text), as the CTO ruling requires. Raise `STATIC_CASES` and `MIN_CASES` by the measured count.
- Item 8d: both wave comments, and the one in `.github/workflows/infra-validation.yml` ("9 boots in three waves of up to three"),
  become "13 rows, 14 boots, in three waves of four, four and five".

### Phase 2 — Items 1, 2, 7, 8b, in the gate

**File `tests/scripts/lib/bastion-host-replace-gate.sh`** (CI-side, not live bytes):

- Add `--retry 2 --retry-max-time 60` to the `bc_curl` calls in `_bhrg_cg_census` and `_bhrg_cg_sent_id`. Never `--retry-all-errors`.
- Comment: which failures curl retries (timeouts, 408, 429, 500, 502, 503, 504), that 401 and 403 are not retried, and that the census
  is read before Sentry, so a retry widens that existing gap (one read ends within about 80 s).
- Added in review: the clock is read before the census, and an id sent at or after that moment is `unread` (Guard 6 row 7). Each
  failed read names the client's exit code and which failures curl retries. An unread clock refuses as `cause=clock_unread`.
- Keep function names, output and the events URL: `scripts/jump-flip-preflight.sh` and `scripts/sentry-events-dataset-pins.test.sh` depend on them.

**File `tests/scripts/test-bastion-host-replace-gate.sh`:**

- *Item 1*, row `F8-T1 the id timer fires within the guard's lookback`. Read the timer and service entries from
  `bastion-cloud-init.yml` (the block is literal, so no render) and `statsPeriod=<n>h` from the gate, exactly one of each.
  `OnCalendar` must be `daily` (86400 s); any other value fails and says to add its period. The `[Timer]` keys must be exactly
  `OnCalendar` and `RandomizedDelaySec`, so an added `AccuracySec=` cannot widen the gap unseen. Require period + delay < lookback,
  the service's `ExecStart` to be `/usr/local/sbin/bastion-connector.sh id`, and the runcmd `systemctl enable --now` line to name the timer.
- *Item 2*, row `F8-T2 the stage the host sends is the stage the guard reads`. Run the real `bastion-connector.sh id` with fake
  `curl` and `hostname`, turn the sent tags into an events body, and finish through the existing `cgread` helper: same id back, and
  `stage%3A<sent stage>%20` in the requested URL. Fail if nothing was sent.
- *Item 7*: add three `control` lines for `cgread`, because it checks three things: a wanted URL substring that is absent, a wrong
  wanted output, and a wrong wanted rc. The first is
  `control "cgread: a wanted URL substring is absent" cgread "ctl" "none" 0 200 '{"data":[]}' "$PIN" "NO-SUCH-URL-SUBSTRING"`.
  Delete F8-24 and the unused `r_f824`, with a note on F8-9 (`cgrow` appends `1 -`, so the two were the same call). Add a note on
  F8-23 saying why it stays.
- *Item 8b*, rows `F8-N1..N3` for each read: real curl through the real `bc_curl` against a loopback `python3` server (copy the
  port-file loop in `scripts/lib/bearer-curl.test.sh`), with a `PATH` shim that rewrites only the two API hosts and exits 64 on any
  other URL. The shim keeps `bc_curl`'s argument filter in the test. Cases: 503 then 200 passes with two requests; persistent 503
  refuses after three; a 200 with a cut body refuses after exactly one. The 503 answers carry the **same valid body** as the 200, so a
  guard that ignores the status code cannot refuse by luck.
- Row `F8-R12 a 200 whose data is an object is unread, never none`: `cgread` with `{"data":{}}`, wanting `unread` and rc 1.
- Extend the suite's one EXIT trap to stop the server.
- Set `MIN_CASES` from a measured run, with the reason.

**File `scripts/lib/test-affected-paths.sh`:** add `apps/web-platform/infra/bastion-connector.sh` and
`apps/web-platform/infra/bastion-cloud-init.yml` to `AFFECTED_TESTS_SCRIPTS_BASTION_HOST_REPLACE_GATE_PATHS`. Items 1 and 2 live in
this suite so that an edit to either side selects them; `infra-validation.yml` would miss an edit to the gate.

### Phase 3 — Item 5, the holders lock

**File `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl`**, run `holders_count_equals_the_lock`. The left side becomes:

```hcl
tonumber(regex("^tunnel_connector_holders ([1-9][0-9]{0,3})$", one([for l in split("\n", file("tunnel-connector-holders.lock")) : l if can(regex("^\\s*[^#\\s]", l))]))[0])
```

This accepts exactly what the Bash reader `connector_holders_expected` accepts.

**File `apps/web-platform/infra/bastion.test.sh`:** extract that left side from the tftest file (exactly one match, else a harness
error), point it at a fixture lock and evaluate it with the suite's `terraform console`. Fixtures and fixed results: the real lock
gives 2; `02`, a duplicated line and a trailing junk line each error.

**File `scripts/tunnel-connector-census.test.sh`:** its `lockcase` rows already test the Bash reader. Add only the missing case, `02`.

### Phase 4 — Item 6a, pin the unit's sandboxing

**File `apps/web-platform/infra/bastion.test.sh`:** extend `tok_ok`, which already collects this unit's `[Service]` lines.
`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes` and `PrivateTmp=yes` must each have their key exactly once with
exactly that value, and no `write_files` entry may sit under `soleur-cloudflared.service.d/`, where a drop-in could undo them.
Mutants edit the rendered text inside that unit only, because the same lines appear in other units.

### Phase 5 — Items 8a, 8e and 9

- **`.github/workflows/scheduled-inngest-health.yml`** (comment only): under `under_expected`, say it opens one deduplicated issue,
  that each later 15-minute run adds a "Still" comment with no throttle, and that the first ok census closes it. No push trigger, so
  the edit starts no run.
- **`apps/web-platform/infra/bastion-connector.test.sh`**: run the `not_installed` row on a copy of the script whose system `PATH`
  literal is replaced by an empty directory; `cmp` proves the edit landed. Only shell builtins run before `command -v cloudflared`.
  No row is added, so `MIN_ASSERTIONS` stays.
- **`scripts/tunnel-connector-census.test.sh`**: one row, built on `git grep`, that lists files with a non-comment use of
  `classify_connector_census` or `connector_census_strict_from_lock` (the first also matches its `_strict` form) in `*.sh`, `*.yml` and
  `*.yaml`, without tests, the defining file and bare `if ! declare -F` probes. It must equal these four:
  `.github/workflows/scheduled-inngest-health.yml`, `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`,
  `tests/scripts/lib/bastion-host-replace-gate.sh`, `tests/scripts/lib/web1-mgmt-failover-gate.sh`. The failure text says to decide the new
  caller's expected holder count, then add it. The mutants run the same function in a scratch repository. Raise `MIN_CASES`.
- **`scripts/lib/test-affected-paths.sh`**: add edges to `AFFECTED_SCRIPTS_TUNNEL_CONNECTOR_CENSUS_PATHS`:
  `glob:<dir>/**.sh` for `.claude`, `.github`, `apps`, `bin`, `infra`, `knowledge-base`, `plugins`, `scripts`, `test` and `tests`;
  `glob:<dir>/**.yml` for `.github`, `apps`, `knowledge-base`, `plugins` and `scripts`; `glob:plugins/**.yaml`; `glob:*.yml` and
  `glob:*.yaml`. Do not use `ALWAYS_ON_SUITES`: it is at its limit, and one more entry needs edits in three other files.

### Phase 6 — PR text and the issue comment

- PR body: the Item Table, the live-bytes statement, `## Merge Effects`, and `Ref #13918` (never `Closes`).
- Post the `## Deferred Comment` text on #13918 and link it from #12868.

## Files to Edit

- `apps/web-platform/infra/bastion.test.sh`
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `apps/web-platform/infra/bastion-connector.test.sh`
- `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl`
- `tests/scripts/lib/bastion-host-replace-gate.sh`
- `tests/scripts/test-bastion-host-replace-gate.sh`
- `scripts/tunnel-connector-census.test.sh`
- `scripts/lib/test-affected-paths.sh`
- `.github/workflows/scheduled-inngest-health.yml` (comment only)
- `.github/workflows/infra-validation.yml` (comment only)

## Files to Create

None.

## Files That Must Not Change

- Live bytes: `apps/web-platform/infra/bastion-connector.sh`, `apps/web-platform/infra/bastion-cloud-init.yml`, `apps/web-platform/infra/bastion.tf`,
  `apps/web-platform/infra/bastion-connector-origins.lock`, and the other `bastion-*.sh` scripts the template embeds.
- By instruction: `scripts/jump-flip-preflight.sh`, `scripts/encryption-posture-ledger.json`.
- Open PRs own: `tests/scripts/test-bastion-host-replace-workflow.sh`, `scripts/guard-vacuity-floor.test.sh`, `knowledge-base/engineering/operations/runbooks/bastion-host.md`.

## Open Code-Review Overlap

- #13789 (one Hetzner identity check for the bastion and inngest replace jobs) names the gate library. **Acknowledge:** a different
  refactor; this PR does not touch identity checks.
- #14542 (heartbeat `.tf` files not declared for a parity suite) names `test-affected-paths.sh`. **Acknowledge:** another suite's array.

## Deferred Comment

Text for #13918:

> Status after PR #14800. Items 1, 2, 3, 5, 7, 8 and 9 are done, and so is the test half of item 6. Two parts of the issue remain.
> Both change bytes the live bastion runs, so they ship with the next planned bastion replace (see also #14586). The follow-ups below
> them change only CI-side files and need no replace. Do the 72 h lookback before the next replace.
>
> **Item 4, connector metrics.** This gap is still open. The activation's 10 of 10 dials passed, but never showed which connector
> served them. The issue's design does not work as written: cloudflared's request and error counters
> (`cloudflared_tunnel_total_requests`, `cloudflared_tunnel_request_errors`) carry no hostname label, and
> `bastion-connector.sh id` runs at start-up, when they are zero. Corrected design: read the counters before and after dialling one
> hostname at a time, and compare the difference. The counters are on the bastion's loopback, `127.0.0.1:20241/metrics`. How an
> off-host caller triggers that read and gets the values back without SSH is not designed yet: settle that first. This should gate
> #12868's after-read. Background: `knowledge-base/project/plans/2026-12-27-test-bastion-connector-test-hardening-plan.md`.
>
> **Item 6, new sandbox directives.** The four directives `soleur-cloudflared.service` already had are now pinned. New ones, and any
> on `bastion-connector-id.service` (root, no sandboxing today), first need a test that starts the real cloudflared under the unit;
> the boot rehearsal uses a stub. `ExecStartPost=-+` runs outside the sandbox.
>
> **72 h lookback, before the next bastion replace.** One lost daily id send can leave 49 h between sends, and the guard looks back 48 h, so the
> bastion's id then reads as none. If web-2's connector is down at that moment, a bastion replace PASSES and removes the only live
> connector. A 72 h lookback (`statsPeriod=48h` in `tests/scripts/lib/bastion-host-replace-gate.sh`) closes that. It also
> changes the tests that pin `48h`, the guard's abort text, `scripts/jump-flip-preflight.sh` (same reader, `bastion_no_identity_48h`)
> and `bastion-host.md`.
>
> **Smaller follow-ups.** The guard takes Cloudflare's connections list as current; how long a dead connector stays listed is not
> measured. `scripts/jump-flip-preflight.sh` keeps its own copy of the holders-lock pattern, which nothing ties to `connector_holders_expected`.
>
> **Runbook, after #14789 merges** (it is editing `bastion-host.md`). Two rows of the replace guard's verdict table need a line.
> `BASTION ID UNREAD`: `cause=sent_after_census` means the bastion's connector sent its id during the check; nothing to fix,
> re-dispatch. `CENSUS UNREADABLE`: curl already retried a timeout, 408, 429, 500, 502, 503 or 504 twice, so wait and re-dispatch; a
> 401 or 403 is a credential fault.
>
> **`scripts/lib/bastion-boot-verify.sh`.** The alert note (`poweroff_note`) and the recovery line for `refused_connector_guard` name
> only a sole live connector. The guard also refuses when the census or the connector's identity did not read. Say both, as the
> script's first error line already does.
>
> Two corrections to the issue text. F8-23 is not redundant: it is the only row of `tests/scripts/test-bastion-host-replace-gate.sh`
> that catches guard mutation G4-M2, so only F8-24 was folded. The holder-swap `_SUITE_BOUNDS` entry can no longer be added, because
> `suite-bounds-ratchet.test.sh` only lets that map shrink.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Assert the connector id timer fires at least once within the guard's 48 h lookback." [issue] | Phase 2, F8-T1 | mapped |
| 2 | "A row that the stage string `bastion-connector.sh` sends (`tunnel_connector`) equals the stage the F8 guard filters on" [issue] | Phase 2, F8-T2 | mapped |
| 3 | "C1 matches the full `why=unreachable <origins>` detail built from `bastion-connector-origins.lock`" [issue] | Phase 1, `warning_is` | mapped |
| 4 | "`bastion.test.sh` runs `bastion-connector.sh probe` against the extracted on-render nft with a fake `setpriv`, asserting all three dials" [issue] | Phase 1, `probe_ok` | mapped |
| 5 | "The `id` mode also sends the bastion cloudflared's `/metrics` request and error counters" [issue] | — | descoped — justification: live bytes; the brief sends such items to a comment, CTO ruling 4-metrics |
| 6 | "The holders-lock tftest row reads the lock with a single-line, `[1-9]`-anchored regex." [issue] | Phase 3 | mapped |
| 7 | "Systemd sandboxing directives on `soleur-cloudflared.service` and the id unit, pinned by rows in `bastion.test.sh`." [issue] | Phase 4 pins the existing four | descoped — justification: new directives are live bytes with no real-binary test, CTO ruling 6-sandboxing |
| 8 | "Add a `control` row for `cgread` … and fold the redundant F8-23 and F8-24 into notes on F8-1 and F8-9." [issue] | Phase 2, control row, F8-24 folded | mapped; F8-23 kept, CTO ruling 7-F8-23 |
| 9 | "The census `under_expected` throttle comment. The guard's read retries. The holder-swap suite's `_SUITE_BOUNDS`. The rehearsal wave comment. The PATH host-dependence" [issue] | Phases 1, 2, 5 | mapped; `_SUITE_BOUNDS` closed by policy P1 |
| 10 | "A row listing every caller of `classify_connector_census`" [issue] | Phase 5, the `git grep` row | mapped |
| 11 | "leave a comment on #13918 for any that do not" [brief] | Phase 6 | mapped |
| 12 | "If an item changes what a live bastion would run (items 4 and 6 may), say so in the PR and do not replace the host." [brief] | Phase 6, Overview | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1 to 5 | "do the other items in the same PR where they fit" | asked |
| Affected-path edges | — | inferred — justification: without them a PR editing one side of a parity row would not run the row |
| `{"data":{}}` row in Phase 2 | — | inferred — justification: without it, removing the guard's shape check answers "no connector" and no row notices |
| Merge hold | "Every production act needs the owner's typed go naming the exact command." | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra`, `scripts` and `tests/scripts`, `.github/workflows` (comments only)
- Planned files: 10 | Estimated changed lines: about 350
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

**If this lands broken, the user experiences:** nothing at first: `app.soleur.ai` does not use the tunnel. But no fix or rollback can ship
while `deploy.`, `ssh.` and `registry.` are dark. Two routes lead there. A wrong PASS lets a bastion replace delete, or the boot check
power off (`scripts/lib/bastion-boot-verify.sh`, one check only), the host of the only live connector. A wrong refusal blocks a needed
replace until a re-dispatch. The retries make wrong refusals rarer. They also widen the time between the census and the id read, so
the guard now refuses an id sent inside it. On the power-off route any refusal leaves an unproven bastion running and files an
`action-required` issue: the safe side, because the old server is already gone.
**If this leaks, the user's data is exposed via:** no new vector. The guard's tokens still travel only through `bc_curl`'s stdin
config, and test tokens are synthesized.

- **Brand-survival threshold:** aggregate pattern

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on seven forks in one batch (2026-12-27). Rulings are in
`knowledge-base/project/specs/feat-one-shot-13918-bastion-connector-test-hardening/decision-challenges.md`. No Product, Legal, Marketing, Sales, Finance,
Support or Operations impact: no user-facing surface, personal data, vendor or cost changes.

## Observability

```yaml
liveness_signal:
  what: "Sentry stage tunnel_connector in the bastion-identity project, plus the tunnel connector census"
  cadence: "daily (id timer) and every 15 minutes (census)"
  alert_target: "GitHub issue opened by scheduled-inngest-health.yml"
  configured_in: ".github/workflows/scheduled-inngest-health.yml"
error_reporting:
  destination: "GitHub Actions job log; each guard read prints one cause= line"
  fail_loud: "the guard refuses the replace and the job fails"
failure_modes:
  - mode: "a guard read still fails after its retries"
    detection: "cause=http_<code> on stderr and an ABORT verdict"
    alert_route: "the failed dispatch or apply job"
  - mode: "the probe parses fewer origins than the lock"
    detection: "bastion.test.sh probe row and rehearsal row C1"
    alert_route: "red PR check"
  - mode: "a holder's connector is not live"
    detection: "under_expected census verdict"
    alert_route: "one deduplicated GitHub issue"
logs:
  where: "GitHub Actions logs; Sentry bastion-identity"
  retention: "GitHub and Sentry defaults, unchanged"
discoverability_test:
  command: "grep -o 'SENTRY_ID_DSN tunnel_connector info' apps/web-platform/infra/bastion-connector.sh"
  expected_output: "SENTRY_ID_DSN tunnel_connector info"
```

## Hypotheses

The network-outage checklist matched on words such as "unreachable" and "timeout". They are test fixture strings here. Nothing
is being diagnosed and no SSH or firewall change is proposed, so the L3 to L7 order does not apply.

## Infrastructure (IaC)

Skipped: no server, service, secret, vendor or persistent process is added. No Terraform resource changes.

## Architecture Decision (ADR/C4)

Skipped: no ownership, tenancy, substrate or trust boundary moves. ADR-327 stays accurate, and no C4 element changes.

## Encryption Posture

Skipped: no data store, connection or cryptography is added. The probe row uses the suite's existing synthesized certificate.

## Guard Contract

Threat model for all seven: accidental drift. A person who edits a guard and its test together is out of scope; review covers that.
No guard here scans a general grammar, a credential or an egress path, so the constraint-first fork does not apply. Rows marked
*existing* are already caught by a named check on `main` and are listed so nobody adds them again.

### Guard 1 — id timer against the lookback

**Property.** The longest gap between two scheduled id sends is shorter than the lookback the replace guard queries.

**Assembly.** The timer's `[Timer]` section, the service's `ExecStart` and the runcmd enable line, all in `bastion-cloud-init.yml`; and the
single `statsPeriod=<n>h` in `bastion-host-replace-gate.sh`.

**Threat model.** Accidental drift. Accepted: a host down, or sends lost, for longer than the lookback. One lost daily send can already leave
49 h against the 48 h lookback, and then the id reads as `none`.

**Anchor.** None stored: both values are read from their live sources.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `OnCalendar=daily` to `weekly` | RED, unknown period |
| 2 | `RandomizedDelaySec=1h` to `25h` | RED, gap exceeds the lookback |
| 3 | `AccuracySec=2d` added | RED, unexpected `[Timer]` key |
| 4 | the timer dropped from the `enable --now` line | RED |
| 5 | the service's `ExecStart` runs `probe` instead of `id` | RED |
| 6 | a second timer entry with another schedule | RED, two entries |
| 7 | harness: `statsPeriod` absent from the gate copy | RED, not zero checked |
| 8 | must-PASS: `RandomizedDelaySec=2h` | PASS |
| 9 | the timer's `[Install]` section dropped | RED |
| 10 | `User=` added to the id service | RED |
| 11 | a second schedule after a blank line | RED |
| 12 | a second timer entry under a quoted path | RED |
| 13 | a drop-in for the timer's name prefix | RED |
| 14 | a later command that disables the timer | RED |
| 15 | a copy of the timer in a directory systemd reads first | RED |
| 16 | must-PASS: a line that only reads the timer's state | PASS |
| 17 | a disable appended to the enable line | RED |
| 18 | a `[Unit]` condition on the id service | RED |
| 19 | `--runtime` on the enable line | RED |
| 20 | a state read that can end the boot script | RED |

### Guard 2 — sent stage equals read stage

**Property.** An id event the host really sends is found by the guard's real reader.

**Assembly.** `send` and the `id` arm of `bastion-connector.sh`; the query and the `select` in `_bhrg_cg_sent_id`. Both filters count, so
both the returned id and the requested URL are checked.

**Threat model.** Accidental drift.

**Anchor.** None stored.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | script copy sends stage `tunnel_conn` | RED, the reader returns `none` |
| 2 | gate copy's query stage renamed | RED on the URL (*existing*: F8-R1) |
| 3 | gate copy's `select(.stage == …)` renamed | RED, `none` (*existing*: F8-R1) |
| 4 | harness: the fake `curl` records no body | RED, nothing was sent |
| 5 | must-PASS: a second event from another stage in the same body | PASS, same id |

### Guard 3 — the probe dials exactly the origins lock

**Property.** For the connector-on render, the origins the probe dials are the lock's data lines: same members, same order, none missing, none extra.

**Assembly.** Lock, then template input, then the nft row in `bastion-cloud-init.yml`, then the probe's `grep`, `head` and `sed`, then the
dial and handshake loops. Two chokepoints: the recorded dial list in `bastion.test.sh`, and the event detail on a real boot in C1.

**Threat model.** Accidental drift.

**Anchor.** The lock is held equal to `bastion.tf` by the tftest and holder-swap rows, not by this guard.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the elements joined with `,` and no space | RED. `main` pins `bastion.tf`'s `join(", ", …)` as text; this row shows what the probe does without the space |
| 2 | the origin row split into two rules (elements sliced from the input) | RED on the dial list while the probe prints `ok` (CTO; also *existing*: egress lint) |
| 3 | the script's `s/ \. /:/g` made non-global | RED on the dial list while the probe prints `ok` (CTO; also *existing*: connector suite) |
| 4 | harness: the lock fixture has no data line, or no `:9443` line | RED with the floor's own message |
| 5 | harness: `setpriv` called with an unexpected argv | RED, exit 64 |
| 6 | C1 predicate: missing, extra or reordered origin, trailing text | RED, four rows |
| 7 | must-PASS: C1 predicate on the exact detail | PASS |

### Guard 4 — the tftest reads the holders lock strictly

**Property.** The tftest's expression returns a number only for a lock with exactly one well-formed data line.

**Assembly.** The left side of the `holders_count_equals_the_lock` condition, extracted from the tftest file. The other two readers,
`connector_holders_expected` and the one in `scripts/jump-flip-preflight.sh`, already apply the same grammar.

**Threat model.** Accidental drift.

**Anchor.** `length(var.tunnel_connector_holders)`, compared by the tftest itself.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | lock value `02` | error; today's regex returns 2 |
| 2 | the data line duplicated | error; today returns 2 |
| 3 | a junk line after the data line | error; today returns 2 |
| 4 | harness: the expression is not found in the tftest file | harness error, not a skip |
| 5 | must-PASS: the real lock, which has comment lines | 2 |

### Guard 5 — the connector unit's sandboxing

**Property.** `soleur-cloudflared.service` keeps its four sandboxing directives, each once, with the exact value, and none of the shapes in the table below undoes them.

**Assembly.** The `[Service]` section of that unit, and every `write_files` path, in the connector-on render.

**Threat model.** Accidental drift. Accepted: `ExecStartPost=-+` runs outside the sandbox by design; another weakening directive, such as
`TemporaryFileSystem=`; a boot script that edits the unit without naming it in `bootcmd` or `runcmd`.

**Anchor.** None stored outside the test. This is a pin of the live value, and review sees any change to it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | each directive removed (four) | RED |
| 2 | each directive weakened, such as `ProtectSystem=full` (four) | RED |
| 3 | each directive overridden by a second, later line (four) | RED, key appears twice |
| 4 | a directive moved to `[Unit]` | RED |
| 5 | a drop-in under `soleur-cloudflared.service.d/` | RED |
| 6 | `ExecStart` with a `+` prefix | RED |
| 7 | a second `User=root` | RED |
| 8 | `ReadWritePaths=/` | RED |
| 9 | a line continuation above a directive | RED |
| 10 | a second copy of the unit in a directory systemd reads first | RED |
| 11 | a boot command that edits the unit, writes a drop-in, or can end the boot script | RED, three rows |
| 12 | an edit appended to the enable line | RED |
| 13 | `--runtime` on the enable line | RED |
| 14 | must-PASS: a new unrelated directive in `[Service]` | PASS |
| 15 | must-PASS: a boot command that only reads the unit's state and ends in `\|\| :` | PASS |

### Guard 6 — the replace guard's reads and its own helper

**Property.** The census is never older than the id judged against it. A transient error on either `bc_curl` read is retried within a fixed bound, every read that does not end in a complete, well-shaped 200 refuses, and
a neutered `cgread` helper stops the suite.

**Assembly.** The two `bc_curl` calls in `_bhrg_cg_census` and `_bhrg_cg_sent_id`; the three checks inside `cgread`. No third read uses this path.

**Threat model.** Accidental drift.

**Anchor.** None stored.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `--retry 2` removed from either read | RED, 503 then 200 |
| 2 | `--retry-all-errors` added to either read | RED, the cut-body row counts three requests, not one (measured) |
| 3 | either read ignores the final status code | RED, persistent 503 with a valid body |
| 4 | the Sentry read's `.data` array check removed | RED, F8-R12: the mutant answers `none` (measured) |
| 5 | harness: `cgread`'s output, rc or URL check neutered | a `control` line stops the suite, one each |
| 6 | must-PASS: the first answer is a 200 | PASS with exactly one request |
| 7 | the refusal of an id sent after the census read began is removed, or given a margin, in the comparison or at the clock read | RED, F8-L13 at the same second (F8-L15: one second earlier is judged); F8-P17 for the plan form |
| 8 | `--max-time 20` removed from either read | RED: the retry mutants' anchor no longer lands |
| 9 | one `field=` column or `per_page=100` dropped from the Sentry URL | RED, F8-R1's URL list |

### Guard 7 — the census caller sweep

**Property.** The set of non-test files that call the census classifier, directly or through its strict wrapper, is the reviewed set.

**Assembly.** Every tracked `*.sh`, `*.yml` and `*.yaml` outside tests and the defining file, searched for the entry-point names.

**Threat model.** Accidental drift. Accepted: a call built from a variable, from another language or file
type, or through another function that calls one of the two.

**Anchor.** The four-file list. Adding a caller needs an edit to it, which review sees.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a fifth file calls `classify_connector_census` | RED, names the file |
| 2 | a fifth file calls only `connector_census_strict_from_lock` | RED |
| 3 | `web1-mgmt-failover-gate.sh` keeps its `declare -F` probe but has its one call commented out | RED, names the file |
| 4 | must-PASS: a file that only mentions the name in a comment | PASS |

## Test Scenarios

- Given the real tree, when each edited suite runs, then it passes at its new floor.
- Given each mutation above, when its row runs, then the row is red for the reason it names, and the mutation is proven to have landed.
- Given a machine with a real `cloudflared` in `/usr/bin`, when `bastion-connector.test.sh` runs, then the `not_installed` row still passes.
- Given a first 503 and then a 200, when the guard reads, then it judges the 200. Given only 503s, it refuses.

## Acceptance Criteria

### Pre-merge (PR)

- [x] `git diff --name-only origin/main...HEAD` lists only the ten files in `## Files to Edit`, plus `knowledge-base/` files.
- [x] `git diff origin/main...HEAD -- apps/web-platform/infra/bastion-connector.sh apps/web-platform/infra/bastion-cloud-init.yml apps/web-platform/infra/bastion.tf apps/web-platform/infra/bastion-connector-origins.lock` is empty.
- [ ] These suites pass locally at their raised floors: `bastion.test.sh`, `bastion-connector.test.sh`, `test-bastion-host-replace-gate.sh`, `tunnel-connector-census.test.sh`, `scripts/jump-flip-preflight.test.sh` (unchanged, still one Sentry request on a 200) and `scripts/sentry-events-dataset-pins.test.sh`.
- [x] The `bastion-boot-rehearsal` CI job passes and its C1 row used the exact probe detail.
- [ ] Every mutation row in `## Guard Contract` exists in a suite (or is a harness check there) and is reported as caught.
- [x] `infra-validation.yml` runs the changed tftest and passes.
- [x] `grep -c 'r_f824' tests/scripts/test-bastion-host-replace-gate.sh` prints `0`, and G4-M2 is still caught by `r_f823`.
- [x] `bash scripts/lint-orphan-test-suites.sh` passes with the new affected-path entries.
- [x] `web-hosts-generic.test.sh` passes with `IP_CEIL` unchanged.
- [ ] The PR body has the Item Table, says no live bastion bytes change, states both merge effects, and says `Ref #13918`.
- [ ] The deferred comment is on #13918 and linked from #12868.
- [ ] Before the merge: the newest push run of `apply-web-platform-infra.yml` succeeded, reports "No changes", and covers the latest infra commit on `main`.
- [ ] The operator's typed go for the merge is recorded (`## Operator Holds`).

**Evidence (2026-12-27, commit `7ffec81a13`, the last commit that changes code).** The owner chose CI over this contended machine, so the
checked boxes rest on CI run 52128793955 (`bastion-boot-rehearsal` 255 assertions, `validate (apps/web-platform/infra)`, and
`deploy-script-tests` 1 to 3 of 4, which include `bastion.test.sh` and `bastion-connector.test.sh`) and on local runs of
the smaller suites. Leg 4 of 4 is red only on `cloudflared-pin-staleness.test.sh`, which is also red on `main` (#14782). Two boxes stay
open: `scripts/jump-flip-preflight.test.sh` has no result yet, because CI skips `test-scripts` on drafts, and two Guard 2 mutants
were caught in a scratch copy only, not by a suite.

### Post-merge

- [ ] The release and the routine apply for the merge commit succeed, and the apply reports no resource changes.
- [ ] The next drift report on #10835 shows no bastion change.

## Risks and Sharp Edges

- **The boot rehearsal needs Docker.** The predicate self-tests cover the new mode first; the C1 row itself is proven in CI.
- **Stray stderr turns C1 red.** The probe runs with `2>&1` and the match is exact. If that happens, fix the cause, do not loosen the match.
- **Step 4 will add origins.** C1's detail is about 60 bytes of the 200 available, and the harness check fails loudly if it no longer fits.
- **Retry timing.** The persistent-503 rows wait about 3 s each. Poll for the test server's port file; do not sleep.
- **The URL is not curl's last argument.** `bc_curl` appends `--config -`, so the shim must search for the URL. A shim that assumes the last position never reaches the server, and every refuse row then passes for the wrong reason. The request counts catch this.
- **Census affected edges are per directory and extension.** A new pair, such as `apps/**.yaml`, needs a new edge. This affects local
  selection only; CI still runs the suite.
- A plan whose `## User-Brand Impact` section is empty or a placeholder fails deepen-plan Phase 4.6.
