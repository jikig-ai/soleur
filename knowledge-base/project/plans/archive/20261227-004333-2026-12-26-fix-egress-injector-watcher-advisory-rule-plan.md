---
title: "fix(egress): correct the injector watcher's advisory rule and scan report"
type: fix
date: 2026-12-26
slug: fix-egress-injector-watcher-advisory-rule
branch: feat-one-shot-14436-iron-proxy-repin
issue: 14436
refs: [14436, 13946, 11637]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(egress): correct the injector watcher's advisory rule and scan report

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). There is no `spec.md` on this branch.

## Enhancement Summary

**Deepened on:** 2026-12-26. **Agents used:** CTO (rulings, then a maintenance read), repository and learnings
research, registry check, SpecFlow, an advisor consult, a catalogue pass over the plan-writing traps, plan review
(simplicity, correctness), then security, test design and a claim check. The other review and research agents were
not run: this change has no database, user interface, Rails, TypeScript or infrastructure part for them to read.

**What changed because of them:**

1. New fields start as `error`. Otherwise an API failure ended the script with no summary line.
2. A scan report must be exactly one document. A prototype let a fixable critical pass in a broken first document.
3. The test tables went from about 45 script runs to 14 new ones, and each batch kills the mutants it is named for.
4. Several rows were reshaped because the first version let a wrong script pass.
5. Cut: a path parity test, a separate pin error word and a check on the scanner's fix state.

## Overview

The daily watcher counts every published upstream advisory as open, even when our pinned version already has
the fix, and it leaves fixable findings of unknown severity out of its gate. This plan corrects both, and adds
a report of how many gating findings sit in the shipped binary and how many in the image's base packages.

**What this PR does not do.** The pin does not move. A CTO ruling of 2026-12-26 holds the re-pin, because no
published iron-proxy release clears every fixable critical and high finding. **The watcher keeps failing after
this change**, on those findings. This PR clears no CVE, does not prove any session row, and does not make the
Sentry check-in read `ok`. The credential broker flag stays off. The PR says `Ref #14436`, and that issue stays
open.

## Research Insights

**Who reads these files.** Nothing outside the suite parses the watcher's output. The suites that do read the
script or its test by content are in the Test Scenarios command list. No repository helper does a strict X.Y.Z
parse with a numeric compare that a script under `scripts/` could reuse, so the rule carries its own.

**Premise validation (2026-12-26).** #14436, #11637, #13946 and #13871 are open. The watcher, its test, the
workflow and the audit file exist on `origin/main`, and nobody has changed them there since this branch started.
The live advisory list returns two published rows, neither withdrawn, one `vulnerabilities` entry each, with the
ranges the brief quotes. The last scheduled run (2026-12-26) concluded `failure`. The collision check names one
other open PR, #14682 (draft, retires the FR-S2 probe). It edits this suite's header comment and the comment
above `MIN_TESTS`. The two PRs do not duplicate work, but whichever lands second gets a small conflict there.

**Measured with a prototype of the rule against the live advisory list (counts only):**

| Pin | Open | Published |
|---|---|---|
| v0.49.0 | 2 | 2 |
| v0.50.0, v0.52.0 | 1 | 2 |
| v0.53.0, v0.56.0 | 0 | 2 |

This matches the CTO agent's figures and closes both advisories at our pin. The live response and the saved scan
were both read before the test tables were written, so the fixtures copy measured shapes.

**Measured from a Grype 0.119.0 scan of the pinned amd64 image (2026-12-26, counts only).** 83 rows. 61 have
`artifact.type` `apk`; 22 have `go-module`, and every location path on those is `/usr/local/bin/iron-proxy`.
There is no other type. By severity: 2 critical, 55 high, 23 medium, 2 low, 1 unknown. All 2 critical, 55 high
and 1 unknown are fixable, so 58 rows gate: 15 in the binary, 43 in the base packages.

**Traps the prototype hit, which the implementation must avoid:**

- In jq, `"" | split(",")` is `[]` and `all` over an empty list is true, so an empty range read as **closed**.
- In jq, `test("^…$")` accepts a trailing newline. Python's `re.match` with `$` does the same.
- The current `GHSA_OPEN_COUNT="$(jq …)"` assignment is unguarded. One row that is a string makes jq fail, and
  `set -e` then ends the script before it prints the summary line.
- jq exits 0 on a file of two documents when only the last one is readable.
- jq errors and Python tracebacks can print input values, so parser stderr goes to `/dev/null`.

**Learnings applied.**

- `knowledge-base/project/learnings/2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md`: set the assertion floor to the real count.
- `knowledge-base/project/learnings/2026-11-02-mutant-rows-that-never-ran-read-as-caught-cve-scan-2a.md`: a mutant row must prove the mutant landed and that the named assertion failed.
- `knowledge-base/project/learnings/2026-11-11-a-whitespace-fixture-that-fails-empty-tests-nothing.md`: `$(…)` strips trailing newlines, so build the newline fixture with a JSON escape.
- `knowledge-base/project/learnings/workflow-issues/2026-12-17-pr3d-remainder-vector-tag-and-assert-fixture-dir-parity.md`: do not put a made-up advisory id next to status words in prose.
- `knowledge-base/project/learnings/2026-10-31-a-counts-only-census-and-its-gate-were-narrower-than-the-claims-they-carried.md`: an error path reports a refusal, not substitute counts.

**Community check.** No registry skill or agent covers this. No external research was needed: the endpoint and
scanner output were measured directly.

**Stacks.** The repository matches the TypeScript and Next.js signatures, but no planned file is TypeScript and
none is under the Next.js app directory, so neither skill has anything to apply here.

**Property List.**

1. An advisory counts as closed only when our pinned version provably has the fix for every entry in it.
2. A truncated advisory list never reads as clean.
3. The daily line shows how many advisories are published as well as how many are open.
4. Every fixable critical, high or unknown-severity finding in the whole image fails the check.
5. The daily line shows how many gating findings are in the shipped binary and how many in the base packages,
   and a scan row that cannot be placed or graded fails the check.
6. The audit file records the rule, the held re-pin and the fact that the check still fails.

**Cut List.**

- Assert that the script's binary path equals the one in the fetch script → no property. A moved binary makes its
  rows unclassified, which already fails (suggested by the CTO agent, cut at plan review).
- A separate reason word for an unparseable pin → no property. `parse_error` already fails the check.
- Follow pagination links → property 2 → failing at 100 rows already covers it (ruled).
- Filter entries by package name → no property (ruled out).
- Six per-severity split fields → property 5 → two fields cover it (CTO ruling below).
- A second, binary-only scan → property 5 → one scan already has the locations (ruled).
- Fail on an unrecognised `fix.state` → no property asked for. Grype is pinned by version and sha256, so its
  vocabulary changes only with a deliberate bump. The CTO agent suggested it as low priority; it adds a gate
  condition nobody asked for, so it is left out.
- A workflow change → no property. The workflow neither parses the summary line nor writes a step summary.
- Posting `ok` whenever the watch completes, routing the alert, any `issues: write` permission → ruled out of
  this PR.

## Files to Edit

- `scripts/egress-injector-watch.sh`: the advisory rule, the page check, the scan report and gate, the header comment.
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`: fixtures, new cases, the assertion floor.
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`: one dated addendum.

## Files to Create

None beyond this plan and its spec files.

## Open Code-Review Overlap

None. 103 open `code-review` issues were searched for the three paths.

## Implementation Phases

### Phase 1: failing tests first (`scheduled-egress-injector-watch.test.sh`)

1. **Stub URL.** Change the curl stub's advisories case to the exact URL ending
   `/security-advisories?per_page=100`. Keep the match exact, so dropping the parameter fails.
2. **Fixture pin.** `setup_fixture_env` writes a `provenance.md` with a made-up all-zero digest, the real
   `mirror_repo` value and tag `v0.56.0`, and `run_watch_case` passes it as `PROVENANCE_FILE`. A later re-pin then
   changes no case. Case (a) keeps reading the real provenance file, so the real table still gets parsed; it takes
   its release tag from that file instead of a hard-coded `v0.56.0`.
3. **Default scan fixture.** Add `artifact.type` and `artifact.locations`, and a second row: unknown severity with no
   fix. Case (a) then proves that row passes (`cve_low=1 `, `cve_unknown=1 `, `cve_fixable_unknown=0 `). Add the same
   two fields to the (d) and (d2) fixtures. Without them every row is unclassified, and (d) and (d2) would still
   pass on the wrong failure, so they now assert `EGRESS_INJECTOR_WATCH_CVE critical=0 high=1 ` and
   `critical=1 high=0 `.
4. **Per-run checks, once, in `run_watch_case`.** Exactly one `EGRESS_INJECTOR_WATCH status=` line. None of these
   in stdout, stderr or the step summary: `CVE-[0-9]`, `GHSA-`, `planted-`, `Planted secret`, the token. Every
   planted name, type, path and severity starts with `planted-`. The literal checks in (a), (d), (d2) and (e) stay.
5. **Advisory cases.** Each asserts the exit code and the exact adjacent pair
   `ghsa_open_count=<n> ghsa_published_count=<m> ` with its trailing space. Text on a `status=` or `reason=`
   line is matched to the end of the line. The two batches hold rows
   that should all read the same way, so one wrong row changes the count.

   | Case | Pin | Rows | Open / published |
   |---|---|---|---|
   | live shapes | v0.56.0 | range `>= 0.25.0` patched `0.53.0`; range `<= 0.23.0, < 0.50.0` patched `0.50.0` | 0 / 2 |
   | live shapes | v0.50.0 | same | 1 / 2 |
   | live shapes | v0.49.0 | same | 2 / 2 |
   | closed batch | v0.56.0 | range `>= 0.9.0` patched `v0.53.0`; two passing entries; range `< 0.9.0` patched `0.9.0`; plus bad shapes that do not count: one withdrawn with `state` published, and one each in state draft, triage, closed and withdrawn | 0 / 3 |
   | open batch | v0.56.0 | the 21 rows below | 21 / 21 |

   Open batch. Each row varies one of the two live shapes, or is not an object at all. The `state` and
   `withdrawn_at` rows also have no entries, because they need an open shape to be counted:
   - patched version: missing; prerelease; two versions; trailing newline (a JSON `\n` escape, because `$(…)` strips a
     real one); above our pin in the second, then in the first, of two entries;
   - range: missing; empty; `< 0.50.0 || >= 0.55.0`; `<= 0.23.0, < 0.55.0` patched `0.50.0` (second bound above
     it); `<= 0.50.0, < 0.50.0` patched `0.50.0` (first bound equal to it); `>= 0.50.0` and `= 0.50.0`, both patched `0.50.0`;
   - row: no entries; the row is a string; `state` missing with no entries; `state` null with no entries;
     an unlisted `state`; a `withdrawn_at` that is empty, `true` or a word.
6. **Page and refusals.**

   | Case | Expected |
   |---|---|
   | 99 closed rows | pass, 0 / 99 |
   | 100 rows: 99 closed and one withdrawn | fail, both counts `error`, `reason=page_full` |
   | pin `v0.056.0` with an empty list (the tag passes the shell shape check, not the strict parser) | fail, both counts `error`, `reason=parse_error` |
   | existing (g1), with the advisories call also answering HTTP 500 | fail, both counts `error` |
7. **Scan cases.** Each asserts exact summary values with a trailing space.

   | Case | Rows | Expected |
   |---|---|---|
   | split | binary: two fixable critical; base packages: two fixable high, one high with no fix | fail; `cve_high=3`, `cve_fixable_critical=2`, `cve_fixable_high=2`, `cve_gating_binary=2`, `cve_gating_userland=2` |
   | unknown | two fixable rows: severity `Unknown` in the binary, no severity in the base packages | fail; `cve_unknown=2`, `cve_fixable_unknown=2`, critical and high 0, `cve_gating_binary=1`, `cve_gating_userland=1`, and the error line shows `fixable_unknown=2` |
   | placement | a fixable critical in the binary, then: an unlisted type; a `go-module` row at the binary's path and a second path, in both orders; a `go-module` row with no locations. The last four are low with no fix | fail; `status=unclassified_rows count=4`, both split fields `error`, and an error line `EGRESS_INJECTOR_WATCH_CVE critical=1 ` with `fixable_critical=1 fixable_high=0 ` and `gating_binary=error gating_userland=error` |
   | severity | one row with an unlisted severity string | fail; `status=severity_sum_mismatch`, both split fields `error` |
   | malformed row | a `go-module` row whose `locations` is a string | fail; `status=jq_error`, every `cve_*` field `error`; the string appears nowhere |
   | two documents | first document: a fixable critical and a row that is a string; second document: clean | fail; `status=invalid_json`, every `cve_*` field `error` |
   | existing (g2), Grype exit 2 | none | fail; every `cve_*` field `error` |

   Added at review (2026-12-26 and 2026-12-27). One cause per case: a userland-only fixable high; a single
   unclassified row; a report whose operating system name is empty, blank or missing (`status=distro_unknown`); and
   each unreadable release or advisory answer. Also: a row with two faults, which must report both, and fixable medium
   and negligible rows, which pass.
8. Add only `?per_page=100` to the script, then run the suite. Without that, every case fails on the stub's URL
   check and the red run proves nothing else. Confirm that each new case has at least one failing assertion for its
   stated reason. Exit code 1 in the failing cases and the leak check are expected to pass already.

### Phase 2: the advisory rule (`egress-injector-watch.sh`, Check 1, the `ADVISORIES_CODE` block)

1. Request `…/security-advisories?per_page=100`. Initialise `GHSA_PUBLISHED_COUNT="error"` beside
   `GHSA_OPEN_COUNT`; under `set -u` an uninitialised field ends the script at the summary line.
2. Keep the HTTP-status, JSON and transport arms as they are.
3. Replace the unguarded jq count with one `python3 -I -` call: quoted heredoc, inside `if …; then`, stderr to
   `/dev/null`, with the advisories file path and `MIRROR_TAG` as arguments. If the pin does not parse, it exits
   non-zero. It prints three integers: open, published and
   raw row count. Python rather than jq because `re.fullmatch` and `str.split` avoid both traps above. The
   existing script already uses the same call shape for `published_at`.

   ```python
   NUM = r"(0|[1-9][0-9]*)"
   VER = re.compile(rf"v?{NUM}\.{NUM}\.{NUM}")
   BOUND = re.compile(r"\s*(<=|>=|<|>|=)\s*(\S+)\s*")

   def ver(s):
       m = VER.fullmatch(s) if isinstance(s, str) else None
       return tuple(int(g) for g in m.groups()) if m else None

   def bound_ok(text, patched):
       m = BOUND.fullmatch(text)
       b = ver(m[2]) if m else None
       return b is not None and (b < patched or (m[1] == "<" and b == patched))

   def entry_closed(e, pin):
       if not isinstance(e, dict):
           return False
       patched, rng = ver(e.get("patched_versions")), e.get("vulnerable_version_range")
       return (patched is not None and pin >= patched and isinstance(rng, str)
               and all(bound_ok(b, patched) for b in rng.split(",")))

   def is_open(a, pin):
       es = a.get("vulnerabilities") if isinstance(a, dict) else None
       return not (isinstance(es, list) and es and all(entry_closed(e, pin) for e in es))
   ```

   A row is taken out only when its `state` is draft, triage, closed or withdrawn, or it has a withdrawal date.
   Every other row counts, so an unreadable row or an unlisted state cannot hide an advisory (changed at review).
4. Accept only a line of exactly three integers, then test the raw row count **before** the open count. At 100 or
   more, leave both counts `error`, print `reason=page_full` and add a failure. On any parse failure do the same
   with `reason=parse_error`.
5. Print `ghsa_published_count` right after `ghsa_open_count` in the summary line. `ghsa_open_count` stays the
   gate, and its error line does not change.

### Phase 3: the scan report and gate (same file, Check 2)

1. Add one constant, `INJECTOR_BINARY_PATH="/usr/local/bin/iron-proxy"`. Initialise the four new fields to
   `error` beside the existing ones.
2. Make the existing shape check refuse a report that is not exactly one document:
   `jq -es 'length == 1 and (.[0] | type == "object" and (.matches | type == "array"))'`. Today two documents pass
   it, and jq exits 0 when only the last one is readable, so a broken first document could hide a fixable critical.
   Then extend the one existing jq program. It prints: total rows, the five known severities, unknown, fixable
   critical, fixable high, fixable unknown, unclassified rows, gating rows in the binary, gating rows in the
   base packages.
   - Unknown severity is `unknown` in any case, or a missing or empty value. Any other string is counted
     nowhere, so the severity sum falls short of the total.
   - A row is `binary` when its type is `go-module`, it has at least one location, and every location path is
     the constant. It is `userland` when its type is `apk`. Anything else is unclassified.
   - A gating row is a fixable critical, high or unknown one.
3. Validate the whole output line with one pattern in place of the seven-way condition, and reset every field to
   `error` when it does not match.
   Before the program runs, refuse a report whose `distro.name` is not a plain lower-case name, with
   `status=distro_unknown` and every field `error` (added at review). Take the row total straight from `.matches`, so
   a filter added in front of the counters breaks the severity sum.
4. Only when step 3 accepted the line, run these checks independently, not as an `elif` chain, so one failure
   cannot hide another. Compute on the parsed numbers. Set the split fields to `error` after the first three
   comparisons and before the counts line, because arithmetic on the word `error` under `set -u` ends the script.
   - unclassified rows above 0 → `status=unclassified_rows count=<n>`, both split fields `error`;
   - the six severity counts do not add up to the total → `status=severity_sum_mismatch`, both split fields `error`;
   - binary plus userland gating rows differ from the whole-image gating total, when nothing is unclassified →
     `status=split_sum_mismatch`, both split fields `error`;
   - fixable critical plus high plus unknown above 0 → the existing counts line, extended with `unknown=`,
     `fixable_unknown=`, `gating_binary=` and `gating_userland=`.
5. Add the new summary fields without splitting any pair the suite matches as one string: `cve_unknown` after `cve_negligible`;
   `cve_fixable_unknown`, `cve_gating_binary` and `cve_gating_userland` after `cve_fixable_high`.
6. Update the header comment for Checks 1 and 2, and define the new words there: gating is fixable critical, high or
   unknown; binary is the one file we ship; userland is the image's base packages; unclassified means the
   classifier needs an update. Leave the xtrace refusal, the scratch directory, the token
   handling, Check 3 and the exit codes alone.

### Phase 4: the audit addendum

Add one blockquote under obligation 9 of the audit file, after its 2026-12-10 addendum and in the same form. It
records: the poll and scan now run daily; the advisory rule in one sentence; the page check; the whole-image
gate with fixable unknown findings included; the information-only split; the held re-pin, to be ruled again on
2027-01-25 or when a flag-on date is set, whichever is first; and that the watcher still fails on fixable
findings, so obligation 9 is not yet met for flag-on. Counts only. No advisory id, CVE id or affected package.
Do not name the `ghsa_*` summary fields there: `scripts/lint-cve-safe-status.py`, a CI gate, reads that field name
as a short advisory id and fails when a word such as the one for an available fix is in the same paragraph.

### Phase 5: verify

1. Run the suite to green, then set `MIN_TESTS` to the exact number of assertions it reports.
2. Drive each mutation in the Guard Contract in a scratch copy of the tree. The script finds `bearer-curl.sh`, and
   the suite finds the script, from their own locations, so a lone copy of the script would test nothing. For each
   mutation confirm that the edit landed and that the named case failed. Record the results in `session-state.md`.
   The mutations are run once and not kept as code.
3. Replay the live advisory list and the saved scan through the stubs from the scratch directory, never from the
   repository. Expect the counts in Research Insights.
4. Run the targeted checks in the Test Scenarios section. CI is the gate for the full battery only; the
   pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Guard Contract

### Guard 1 — advisory closure

**Property.** An advisory is counted closed only when our pin is at or above one strict fixed version for every
one of its entries and no bound of its range reaches that fixed version.

**Assembly.** Every row of the advisories response passes through `is_open`; every entry of a row passes through
`entry_closed`; every comma-separated part of a range passes through `bound_ok`; every version string, the pin
included, passes through `ver`. The one consumer is the summary line and gate in Check 1. There is no second
path that reads an advisory.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | compare version strings instead of integer triples | RED: closed batch |
| 2 | `all` over entries becomes `any`, so the first entry can decide | RED: open batch |
| 3 | drop the "at least one entry" condition | RED: open batch |
| 4 | in `ver`, `fullmatch` becomes `match` | RED: open batch |
| 5 | in `bound_ok`, `fullmatch` becomes `match` | RED: open batch |
| 6 | drop the range check, or check only the first or only the last bound | RED: open batch |
| 7 | let `<=` equal the fixed version | RED: open batch |
| 8 | refuse an equal strict `<` bound | RED: live shapes at v0.56.0 |
| 9 | own dispatch: the block prints `0 0 0` without reading the file | RED: every advisory case except (g1), which never reaches the parser |
| 10 | skip rows that are not objects, or count a row only when `state` is exactly `published` | RED: open batch |
| 11 | let the last entry decide | RED: open batch |
| 12 | let a `>=` or `=` bound equal the fixed version | RED: open batch |

**Harness rows.** Emptying the open batch must fail its exact count. Must-pass inputs that differ from the live
shapes: the closed batch.

### Guard 2 — a full page is not a clean list

**Property.** When the response holds 100 rows or more, the check fails and neither count is a number.

**Assembly.** The raw row count from the parser, tested before the open count, on the only request that reads
advisories. The page size is in the request URL, which the stub matches exactly.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `>= 100` becomes `> 100` | RED: the 100-row case |
| 2 | count published rows instead of raw rows, with one withdrawn row among the 100 | RED: the 100-row case |
| 3 | drop `?per_page=100` | RED: every case that expects a number for the advisory counts, through the exact stub URL |
| 4 | own dispatch: remove the page check | RED: the 100-row case, where no row is open |

**Harness rows.** The 99-row case must pass, so a check that always refuses is caught.

### Guard 3 — every scan row is graded, placed and gated

**Property.** Every scan row has a known severity and a known place, and any fixable critical, high or
unknown-severity row fails the check.

**Assembly.** `.matches[]` of the one whole-image report that names its operating system, read by one jq program; the severity sum against the
row total; the split sum against the whole-image gating total; the gate. The place rule reads `artifact.type`
and every member of `artifact.locations`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop fixable unknown from the gate, from the gating total or from the split | RED: unknown case |
| 2 | treat every other severity string as unknown | RED: severity case |
| 3 | classify `go-module` by type alone | RED: placement case, by its count |
| 4 | `all` over locations becomes `any`, or an empty list passes | RED: placement case, by its count |
| 5 | check only the first row's place | RED: placement case, whose first row is valid |
| 6 | put the checks back in an `elif` chain | RED: placement case, whose counts error line disappears |
| 7 | count userland rows without the "fixable" condition | RED: split case, with `status=split_sum_mismatch`; no input reaches that check, so only this mutation proves it |
| 8 | cap any new counter at 1 | RED: split, unknown or placement case |
| 9 | drop `2>/dev/null` from the jq call | RED: malformed-row case, through the leak check |
| 10 | drop the one-document condition from the shape check | RED: two-documents case |
| 11 | own dispatch: the program prints zeros without reading `.matches` | RED: every scan case except two documents, malformed row and (g2); case (a) included |
| 12 | gate on the binary's findings only | RED: userland case |
| 13 | print the unclassified, distro or read error without failing the run | RED: its one-cause case |
| 14 | drop the operating system check | RED: the three operating system cases |
| 15 | add a scanner flag, or scan another digest | RED: the whole scanner call is compared |

**Harness rows.** Removing `artifact.type` from the default fixture must turn case (a) red. Must-pass input that
differs from the default: none needed beyond case (a), which carries both a low row and an unknown row with no fix.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing today. The watcher runs in GitHub Actions, and nothing
  runs the injector binary while the credential broker flag is off. A wrong "closed" could later let the flag go
  on with an unfixed advisory in the component that handles a user's GitHub credential.
- **If this leaks, the user's data is exposed via:** no user data is read. The leak to avoid is ours: naming an
  unfixed finding in a public log. The watcher prints counts only, and the tests plant ids and check for them.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** `none`, because this changes a read-only report on an image that
  nothing executes, every uncertain input counts as open or fails, and the check stays red either way; the
  broker work itself keeps its `single-user incident` threshold.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor scheduled-egress-injector-watch, one check-in per scheduled run"
  cadence: "daily, 06:17 UTC"
  alert_target: "none yet; the monitor stays unrouted by ruling until one scheduled check-in reads ok (#14436)"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf (not changed here)"
error_reporting:
  destination: "GitHub Actions run log and conclusion; Sentry check-in status error"
  fail_loud: "::error::EGRESS_INJECTOR_WATCH_* lines, the EGRESS_INJECTOR_WATCH status=fail line, exit 1"
failure_modes:
  - mode: "advisory list full, malformed or unreadable"
    detection: "EGRESS_INJECTOR_WATCH_GHSA reason=page_full, parse_error, invalid_json or transport_error, or http_code=<n>; both counts read error"
    alert_route: "failed run and Sentry error check-in"
  - mode: "a scan row cannot be placed or graded"
    detection: "EGRESS_INJECTOR_WATCH_CVE status=unclassified_rows, severity_sum_mismatch or split_sum_mismatch"
    alert_route: "failed run and Sentry error check-in"
  - mode: "the scan failed, or its report is unreadable or names no operating system"
    detection: "EGRESS_INJECTOR_WATCH_CVE status=scan_error, invalid_json, distro_unknown or jq_error; every cve_* field reads error"
    alert_route: "failed run and Sentry error check-in"
  - mode: "fixable critical, high or unknown-severity findings (the expected state after this PR)"
    detection: "EGRESS_INJECTOR_WATCH_CVE counts line and cve_fixable_* fields"
    alert_route: "failed run and Sentry error check-in"
logs:
  where: "GitHub Actions run logs of scheduled-egress-injector-watch.yml"
  retention: "the repository's Actions log retention"
discoverability_test:
  command: curl -s https://api.github.com/repos/jikig-ai/soleur/actions/workflows/scheduled-egress-injector-watch.yml/runs?per_page=1
  expected_output: "completed"
```

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled three details the binding rulings left open (2026-12-26). They are recorded
in `knowledge-base/project/specs/archive/20261227-004333-feat-one-shot-14436-iron-proxy-repin/decision-challenges.md`:

1. A scan row is in the binary only when its type is `go-module` and every location is the binary's path.
2. Unknown severity is the literal word or a missing value. Any other string fails the severity sum.
3. The split is two fields, `cve_gating_binary` and `cve_gating_userland`, over gating rows only.

Its risk list is folded into Phases 1 to 4, except the `fix.state` check (see the Cut List). No architectural
decision: no component, boundary or data flow changes, and an engineer reading the current records would not be
misled.

**C4.** No change. Checked against `model.c4`, `views.c4` and `spec.c4`: the external systems this touches
(GitHub API, GHCR, Sentry) and the scheduled watcher on the `github -> sentry` edge are already modelled, its
description there stays accurate, there is no new actor or access relationship, and
`plugins/soleur/test/c4-count-parity.test.sh` is green.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "A published, non-withdrawn advisory is closed for our pin only if it has at least one `vulnerabilities` entry and EVERY entry passes all of" | Phase 2, Guard 1 | mapped |
| 2 | "Request per_page=100 and fail the check when 100 rows come back." | Phase 2, Guard 2 | mapped |
| 3 | "`ghsa_open_count` remains the gate; print a new `ghsa_published_count` beside it." | Phase 2 step 5 | mapped |
| 4 | "Report an information-only split into binary and userland; an unclassified row or a sum mismatch fails." | Phase 3, Guard 3 | mapped |
| 5 | "Fixable findings of unknown severity are also reported and gate." | Phase 3, Guard 3 | mapped |
| 6 | "a dated addendum in knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md" | Phase 4 | mapped |
| 7 | "Touch the workflow … only if its summary or output parsing needs the new fields." | No change: the workflow parses no field and writes no summary | mapped |
| 8 | "Both must read closed at pin v0.56.0." | Phase 1 step 5, AC1 | mapped |
| 9 | "The watcher will still fail after this PR, on CVEs, and the plan must say so" | Overview, Phase 4, AC8 | mapped |
| 10 | "no real CVE ids, advisory ids or affected package names" | Phase 1 step 4, AC6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/egress-injector-watch.sh`, Phases 2 and 3 | asks 1–5 | asked |
| `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`, Phase 1 | "test fixtures use made-up ids", asks 1–5 | asked |
| Audit addendum, Phase 4 | ask 6 | asked |
| Fixture pin in every case, Phase 1 step 2 | — | inferred — justification: the rule must be tested at four pins, and the fixtures would otherwise break on the re-pin this issue still owes |
| One-document check on the scan report, Phase 3 step 2 | — | inferred — justification: without it a fixable critical in a broken first document passes the gate, which ask 5 forbids |
| Comment on #14436 with the review follow-ups, AC12 | — | inferred — justification: they were found here, and an unrecorded gap is lost |
| Guarded parser call that always reaches the summary line, Phase 2 step 3 | — | inferred — justification: the rule needs a parser, and an unguarded one ends the script with no report |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 3 | Estimated changed lines: about 330
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [x] AC1: with both live shapes, the suite asserts 0 open of 2 published at pin v0.56.0, 1 of 2 at v0.50.0 and
      2 of 2 at v0.49.0.
- [x] AC2: the closed and open batches assert exact counts, and each open row varies a live shape or is
      not an object.
- [x] AC3: 100 rows fail with both counts `error`; 99 closed rows pass.
- [x] AC4: a fixable unknown-severity finding, an unclassified row and an unlisted severity each fail the check; a
      classification failure does not hide a fixable critical; the split check is proven by Guard 3 mutation 7.
- [x] AC5: every case that gets past setup prints exactly one `EGRESS_INJECTOR_WATCH status=` line.
- [x] AC6: no real identifier is added. Package names are compared with the saved scan from the scratch directory,
      printing a hit count only, and any hit is read by hand. For ids, this prints nothing:
      `git diff origin/main...HEAD | grep '^+' | grep -oE 'CVE-[0-9]{4}-[0-9]+|GHSA(-[0-9a-z]{4}){3}' | grep -vE '^CVE-2099-|^GHSA-xxxx-yyyy-zzzz$'`
      It counts only when `git diff --quiet origin/main...HEAD` exits 1; an unresolved ref also prints nothing.
- [x] AC7: `git diff --name-only origin/main...HEAD` lists only the three files above and files under
      `knowledge-base/project/`.
- [ ] AC8: the PR body and the addendum say that the watcher still fails and the re-pin is held, use
      `Ref #14436`, and do not claim that any CVE is gone.
- [x] AC9: `bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh` passes with `MIN_TESTS` equal to
      the reported number of assertions, and every Guard Contract mutation was seen to fail.
- [x] AC10: existing assertions on the xtrace refusal, scratch cleanup and token handling are unchanged and pass.

### Post-merge

- [ ] AC11: the agent reads the first run on the merged commit (the next scheduled run, or a read-only
      `gh workflow run scheduled-egress-injector-watch.yml`) and confirms the line reads `status=fail`; that the advisory
      pair equals the rule's result on the live list read at the same time (0 and 2 on 2026-12-26); and that every
      `cve_*` field is a number unless a `status=` line explains it. A failed conclusion is the expected result. #14436 stays open.
- [ ] AC12: #14436 carries one comment that says this PR did not move the pin and lists the review follow-ups that
      belong to later PRs. At the re-pin: tie `mirror_tag` to `digest`; compare `cve_gating_binary` with a scan of the old
      pin; and if we build the image ourselves on a base other than Alpine, extend the classifier, because a scratch
      base reads `distro_unknown` and other package types read as unclassified. With the alert: the routing note in
      `cron-monitor-alerts.tf` (it names #13946), its comment in `cron-monitors.tf` and the parity test that pins the text. In `scripts/image-cve-scan.sh`: count fixable unknown severity and refuse a two-document report.

## Test Scenarios

The cases are the tables in Phase 1. All are integration tests of the script with stubbed `curl` and `grype`.

Targeted commands:

```bash
bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh
shellcheck -x scripts/egress-injector-watch.sh plugins/soleur/test/scheduled-egress-injector-watch.test.sh
bash scripts/workflow-consumer-suites.sh --census-check
bash plugins/soleur/test/fixture-relative-assert.test.sh
bash plugins/soleur/test/fixture-dir-operand-assert.test.sh
python3 scripts/lint-trap-tempfile-ownership.py
bash tests/scripts/test-argv-bearer-sweep.sh
bash scripts/markdown-lint.sh knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md
python3 scripts/lint-cve-safe-status.py
(cd apps/web-platform && ./node_modules/.bin/vitest run test/infra/iron-proxy-image-pin.test.ts -t "Guard 5|production configuration|allowlisted")
```

## Risks and Notes

- **Conflict with #14682.** Both edit the lines around `MIN_TESTS`. The second to merge keeps
  both comments, runs the suite, and sets the floor to the number it reports.
- **A scan that names no operating system no longer reads as clean.** If Grype cannot identify the image's operating system it leaves out that
  system's advisories, so the counts read too low, or zero, with exit 0. The plan first left this older gap to an issue comment; the review panel asked for the fix here,
  and `scripts/image-cve-scan.sh` already refuses that case. The watcher now fails with `status=distro_unknown`.
- **No check on the package an entry names.** Ruled out by the CTO agent. An entry for a sibling package with its
  own lower version line would be compared with our pin. Both live entries are for the module we pin.
- **Counts drift.** The vulnerability database changes daily, so the post-merge check asserts numbers only where
  they do not depend on it.

## References

- Issue #14436; related #13946, #11637; draft PR #14769
- `knowledge-base/project/specs/archive/20261227-004333-feat-one-shot-14436-iron-proxy-repin/decision-challenges.md`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
