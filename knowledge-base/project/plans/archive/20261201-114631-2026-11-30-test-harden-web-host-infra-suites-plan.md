---
title: "test: harden kernel-settle, gate and web-hosts suites (P3 follow-ups from #12613 review)"
type: chore
date: 2026-11-30
slug: test-harden-web-host-infra-suites
branch: feat-one-shot-12659-web-host-suite-hardening
issue: 12659
epic: 9421
lane: cross-domain
brand_survival_threshold: none
---

# test: harden five web-host infra suites

Ref #12659, Ref #9421. Draft PR #13208. Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

Re-check every item of #12659 (body and comment) against main, then close the gaps that are still open in five named suites. Test files only: no product file, workflow, `.tf` or `tests/scripts/lib` file changes. All eight in-scope items are still open on `e8599556bd`.

**Does merging this alone mutate production?** Four of the five suites sit under `apps/web-platform/infra/**`, so a merge to main starts the push run of `apply-web-platform-infra.yml`. This diff changes no resource and no trigger hash, but that run applies whatever main carries at that moment. This is why the merge hold exists, and it is the first line of the PR body.

## Enhancement Summary

**Deepened on:** 2026-11-30. **Reviewers:** DHH, Kieran, code-simplicity, test-design (fan-out scaled to a small test-only change); CTO rulings F1 to F4; learnings and functional-discovery. All halts (4.6 to 4.13) pass; 4.5 and 4.55 not triggered; precedent for the self-test and floor shape is `kernel-currency.test.sh` and `web-hosts-generic.test.sh`.

Changes from review: committed mutants cut to the named set (the rest are work-time evidence); two renders instead of four; `%{` directive multiset and bare `${}` rows; anchored whole-condition EU match; bounded render; reports kept apart per render; `-ne` kept in fresh-boot-ready; tautological row and a concurrency-dependent criterion removed.

## Re-check of #12659 (measured on a copy of main, 2026-11-30)

Each mutation below was applied to a copy (`git archive HEAD` into a scratch repository), confirmed to land, and the unmodified suite run.

| # | Item | Result on main | Disposition |
|---|---|---|---|
| K1 | Reboot regex misses `/sbin/reboot`, `/usr/sbin/reboot`, `shutdown --reboot` | `/sbin/reboot` and `shutdown --reboot` runcmd items inserted: rc=0 | fix |
| K2 | Pre-settle items pinned by shape only | hosts_deny host swapped, arm's `HOME` changed: rc=0 both | fix |
| K3 | Only the false/false render is checked | item under `%{ if web_tunnel_connector }` before settle: rc=0 | fix |
| K4 | No `K=` / `KT=` parity | `head -1` to `tail -1` on either side: rc=0 in kernel-currency and fresh-boot-ready | fix |
| K5 | Record the target in the marker | needs `cloud-init.yml` | leave open (OUT) |
| K6 | `sleep 600` against the shutdown hold | needs a host/image read and `cloud-init.yml` | leave open (OUT) |
| K7 | `rm -f $S \|\| on_err` without `why=` | needs `cloud-init.yml` | leave open (OUT) |
| F1 | `no()` no self-test; floor routed through `no()` | `no()` neutered + a case deleted: rc=0, "74 passed"; `no()` not counting + a real defect: rc=0 | fix |
| L1 | PASS+FAIL==TOTAL | `assert_grep` FAIL increment dropped + app A record pointed at `web-3` in `dns.tf`: prints FAIL, "684 passed, 0 failed, 685 total", rc=0 | fix |
| L2 | `SOLEUR_GATED_HOST` parity | belongs to step 5 | leave open (OUT) |
| W1 | Key-shape validation on `var.web_hosts` | needs `variables.tf` | leave open (OUT) |
| W2 | Pool origin `name`, `address`, `enabled` | each mutated: rc=0 | fix |
| W3 | Boot-trail timeout re-read fixture | belongs to `fresh-host-boot-trail.test.sh`, not one of the five | leave open |
| W4 | Fold the two workflow-copy parity blocks | refactor that closes no mutation | leave open (CTO F2) |
| E1 | Every `contains()` read as an EU set | non-location `contains()`: rc=1 with the misleading drift text | fix |

After this PR, #12659 stays open with K5, K6, K7, L2, W1, W3, W4.

## Implementation

1. **`kernel-currency.test.sh`**
   - Raw-template rows (no render needed, next to the existing ones). K4: the `K=$(dpkg-query…` line of `cloud-init.yml` (with `$$` read as `$`) and the `KT=$(dpkg-query…` line of the bootstrap (minus `2>/dev/null`) are each found exactly once (counting every `K=` / `KT=` assignment, so a second one reds) and are equal from `dpkg-query` on; two in-suite mutants (`head -1` to `tail -1` per side). K3 closure: the sorted multiset of `%{…}` directives is exactly the two `if`s and two `endif`s, and every unescaped `${…}` is a bare identifier (a ternary is an unrendered conditional).
   - K3: a `render <colocate> <connector> <out>` function, bounded with `timeout 120` as `con()` in `web-hosts-generic` is (the unbounded console hung past 90 s twice at plan time under load 60); the existing false/false render feeds every current row. One true/true render (harness exit, at top level and not inside `$(…)`, if it equals false/false); its report minus `reboots_in_runcmd` equals the base's, and its own reboot count is 1. Each render gets its own extract output files: `settle.sh` and `report` feed later rows.
   - K2: `extract.py` writes `pre_pins=<name>:<sha256 first 12>,…`, taken from `S[]` before the sandbox rewrite, whole-line shell comments dropped unless the previous line ends in `\` (CTO F1). One row; the failure prints the new pins. Measured: the five digests are the same in all four flag combinations.
   - K1: `(^|[;&|(\s])(?:/(?:usr/)?s?bin/)?(reboot|shutdown\s+(?:-r|--reboot)|systemctl\s+reboot)(?=[\s;&|)]|$)`. Measured: counts 1 in all four renders today, counts `/sbin/reboot`, `/usr/sbin/reboot`, `shutdown --reboot`, `/usr/sbin/shutdown -r`, `reboot||:`, `$(reboot)`, and not `/run/reboot-required`.
   - Two in-suite mutants on a rendered copy of `cloud-init.yml` (landing checked): K1, the four spellings plus `/run/reboot-required` in a post-settle item gives a count of 5; K2/K3, one word changed in arm, hosts_deny, networkctl and apt plus an item under `%{ if web_tunnel_connector ~}` changes all four pins and the true/true `pre_names`. The other Guard 1 and Guard 2 rows run at work time. `MIN_CASES` re-measured (36 today, 40 rows run).
2. **`fresh-boot-ready.test.sh`**: self-test for `ok()`/`no()` right after their definitions (exit 2 unless both counters moved, then reset); the assertion floor and the mutation-row count become `printf` + `exit 1` placed before the summary line. Keep the literals `75` and `26` (re-measured) and the `-ne` form (the count is exact, and `guard-vacuity-floor`'s deferred ledger is at 47 of 47: do not add a `-lt` floor shape). Nothing near the doppler stub (PR 13006).
3. **`lb-weight-gate.test.sh`**: after the `MIN_CASES` check and before the `FAIL` check, `printf 'GUARD FAIL: accounting: PASS + FAIL = %d != TOTAL %d …'` and `exit 2`. `MIN_CASES` stays 685 (re-measured; the identity is not a case).
4. **`web-hosts-generic.test.sh`**: `origins_shape <file>` prints every brace-balanced `origins { }` or `dynamic "origins" { }` block of `cloudflare_load_balancer_pool.web_1`, whole-line comments dropped, whitespace squeezed; it prints a marker instead if the file holds a `/*` (0 today). One exact-equality row (pins `for_each`, `name`, `address`, `enabled`, `weight`; a second block or an added attribute reds). The label may be quoted or not (`dynamic origins {`). In-suite mutants: name, address, enabled, added attribute (CTO F4); must-PASS: re-aligned whitespace plus a comment line. The second-block mutant runs at work time. Placed after the ungated-precondition row, away from PR 13169's hunks. `MIN_CASES` re-measured from 58.
5. **`tests/scripts/test-eu-location-allowset-parity.sh`**: the match is anchored on `^[[:space:]]*condition[[:space:]]*=` (today a commented-out condition still counts as a site). A listed site must be the whole condition (optional `alltrue([for h in values(var.web_hosts) : … ])` wrapper, then end of line), so `… \|\| var.location == "ash"` reds the multiset. `tf_allowsets <file>` emits `<second-arg> <sorted set>` for every `contains([…], X)` on a `condition =` line, keeping only `var.location`, `var.registry_location`, `h.location`. Rows: the sorted multiset of second arguments equals those three (replaces the bare count); each set is canonical; no unlisted `contains()` has a second argument matching `location|region|datacenter` (any case) or a list holding a Hetzner code (`fsn1 hel1 nbg1 ash hil sin`) (CTO F3). In-suite fixtures: a non-location `contains()` must PASS; a fourth `contains(["ash"], var.backup_location)` and a commented-out listed site must each be seen. The rest run at work time. Keep the header comment true.

Implementation order is 3, 2, 5, 4, 1 (smallest first). Expected size about 90 to 100 lines. In-suite mutants are the ones named above; every other Guard Contract row is executed at work time on a copy and pasted into the PR body.

**Work-phase traps.** Mutation copies: `git archive HEAD -- apps/web-platform/infra .github scripts tests plugins/soleur/scripts apps/web-platform/server knowledge-base/engineering/operations` into a scratch directory, `git init` + `git add -A` (no commit); a smaller subset makes `lb-weight-gate.test.sh` abort early with no Results line, which looks like a RED. Never write a `"web-1"` or `10.0.1.10` literal into a suite other than `web-hosts-generic.test.sh` (its ratchet counts them). Never edit the `kill` line of the `reboot` stub (`ancestor-signal-helpers.baseline.txt`). A new `%{` in a suite heredoc or `$${` in an `sed` must be checked against the real render.

## Research Insights

- **Premise validation.** #12659 open, #9421 open, #12931 open, #12613 merged; PRs 13154, 13189, 13169 are drafts, 13006 is open. Collision check for 12659: only this branch's own PR 13208. Files of 13154 and 13189 do not intersect the five suites. No `.tf` names a suite in a `file*`/`templatefile` expression: the five suites appear in `.tf` comments only, so no Terraform trigger hashes them.
- **Property list.** P1 a second reboot form in runcmd is counted; P2 any text change in an item that runs twice is a deliberate edit; P3 a conditional pre-settle item is seen; P4 the settle and readiness targets are resolved by the same expression; P5 a neutered verdict helper cannot leave a suite green; P6 a pool origin cannot change target, name or enabled state unnoticed; P7 only EU location sites are read as EU location sets, and every one of them is.
- **Cut list.** Call-site counter in `fresh-boot-ready` (P5 is bought by the self-test plus the exact floor); a self-test and floor for the EU suite (not asked); W4 (closes no mutation).
- **Existing mechanisms read:** `c3_dynamic_ok` pins one dynamic and zero static blocks, `for_each` and weight, not name, address or enabled; `kernel-currency` and `web-hosts-generic` already carry the ADR-193 self-test/floor shape to copy.
- **Learnings:** `2026-09-18-every-instrument-i-built-to-check-the-guards-needed-checking.md`, `2026-09-24-i-parked-a-fix-for-a-cause-i-never-tested-and-my-stubs-could-not-see-the-device.md` (floor via printf), `2026-07-14-cloud-init-templatefile-escaping-and-ci-deploy-payload-testing.md`, `test-failures/2026-10-07-a-behavior-preserving-grep-conversion-needs-rows-that-see-discrimination.md` (near-miss rows).
- **Runtimes on this machine:** kernel-currency 1.6 s, fresh-boot-ready 7.5 s, web-hosts-generic 3.5 s, lb-weight-gate 42 s, EU under 1 s, `scripts/guard-vacuity-floor.test.sh` 2 min (32 passed today).
- **Found, not fixed here:** `var.grok_dogfood_location` says "Must be EU" and has no validation (`variables.tf`, OUT). Filed as #13209. The comment at `variables.tf` that tells authors to avoid `contains()` goes stale when this merges; it is listed on #12659.
- **Functional overlap:** none in community registries.

## Guard Contract

Superseded where they differ, including the Cut list: the rulings in `decision-challenges.md` (same branch) are normative.

### Guard 1 — kernel-currency: pre-settle text, conditionals and reboot count

**Property.** Every runcmd item that runs before the settle reboot is exactly the reviewed text in every render of the template, and runcmd holds exactly one reboot call in any accepted spelling.

**Assembly.** `runcmd` items before the settle item (the settle item itself is covered by the behaviour rows) of the YAML parsed from the false/false and true/true renders; the template's complete `%{…}` directive multiset and its `${…}` interpolations (the chokepoint: any other conditional reds before it goes unrendered); every runcmd item for the reboot count.

**Mutation matrix.**

| # | Mutation (on a copy, must land) | Must red |
|---|---|---|
| 1 | one word changed in arm, hosts_deny, networkctl and apt (four names in one copy) | all four pins differ |
| 2 | `%{ if web_tunnel_connector ~}` item inserted before settle (second member after a compliant first) | the true/true report, not false/false |
| 3 | a third `%{ if x }` or an `%{ else }` (raw copy, no render) | directive multiset row |
| 3b | `${host_name == "a" ? "b" : "c"}` added (raw copy) | bare-identifier row |
| 4 | `/sbin/reboot`, `/usr/sbin/reboot`, `shutdown --reboot`, `/usr/sbin/shutdown -r` added after settle | reboot count is 5 |
| 5 | a comment inserted after a `\` continuation in the arm | arm pin |
| 6 | dispatch: the true/true render called with false/false | harness exit (renders equal) |
| H1 | harness: a mutant whose `from` text is absent | "did not land" failure |
| P1 | must PASS: a full-line comment edited in the arm; `/run/reboot-required` in a post-settle item | unchanged report |

**Anchor.** The pins are in the diff that could also edit the item, so this proves consistency and makes the edit deliberate; the reviewer of the infra diff is the outside check.

### Guard 2 — kernel target parity

**Property.** The settle item and the readiness verdict resolve the kernel target with the same expression.

**Assembly.** The single `K=$(dpkg-query` line of `cloud-init.yml` and the single `KT=$(dpkg-query` line of `soleur-host-bootstrap.sh`; zero or two matches on either side is a failure.

**Mutation matrix.**

| # | Mutation | Must red |
|---|---|---|
| 1 | `head -1` to `tail -1` in K | parity |
| 2 | `head -1` to `tail -1` in KT | parity |
| 3 | K line removed (both sides empty would compare equal) | count-is-one check |
| 4 | a second KT line added after the first | count-is-one check |

### Guard 3 — fresh-boot-ready instrument

**Property.** A `no()` that stops counting, or a missing group of rows, cannot end in exit 0.

**Assembly.** `ok()`/`no()` (the only writers of `pass`/`fail`, plus `verdict`/`mut_row` which call them), the assertion floor, the mutation-row count. Limit: one case swapped for a duplicate of another keeps both counts.

**Mutation matrix.**

| # | Mutation of the suite copy | Must red |
|---|---|---|
| 1 | `no() { :; }` | self-test, exit 2 |
| 2 | `ok()` without its increment | self-test, exit 2 |
| 3 | `case_token;` removed (and `no()` rebound to a no-op after the self-test) | printf floor, exit 1 |
| 4 | one `mut_row` removed, floor lowered to match | mutation-row count, exit 1 |
| P1 | must PASS: a label text changed | exit 0 |

### Guard 4 — lb-weight-gate accounting

**Property.** Every counted case produced exactly one counted verdict.

**Assembly.** All sites that move `TOTAL`, `PASS` or `FAIL` (`pass`/`fail`, `assert_grep`, `assert_no_grep`, `c3d`, `c4_ok`/`c4_bad`, `srow`, the A1 and §SK rows): the identity reads the three totals at the end, so it does not list them. Limit: a FAIL increment turned into a PASS increment keeps the identity; a helper self-test is outside this item.

**Mutation matrix.**

| # | Mutation of the suite copy | Must red |
|---|---|---|
| 1 | `assert_grep`'s FAIL increment dropped + the app A record moved to `web-3` in the `dns.tf` copy | identity, exit 2 (rc=0 today) |
| 2 | `c4_ok`'s PASS increment dropped | identity |
| 3 | a `TOTAL` increment added with no verdict (second member) | identity |
| 4 | dispatch: `TOTAL` reset to the sum of PASS and FAIL before the check (harness edit) | row 1 stays green, shown as the control that the identity is what reds row 1 |
| P1 | must PASS: one more passing case | exit 0 |

### Guard 5 — pool origin shape

**Property.** The GA pool has one origins block, over `var.web_hosts`, with the reviewed `name`, `address`, `enabled` and `weight` and nothing else.

**Assembly.** Every `origins` or `dynamic "origins"` block inside `cloudflare_load_balancer_pool.web_1`.

**Mutation matrix.**

| # | Mutation (on a copy of `cloudflare-lb.tf`) | Must red |
|---|---|---|
| 1 | `name = "x"` | shape |
| 2 | `address = hcloud_server.web["web-1"].ipv4_address` | shape |
| 3 | `enabled = false` in the origin | shape |
| 4 | an added attribute | shape |
| 5 | a second dynamic origins block after the first | shape |
| H1 | harness: mutant text absent | "did not land" failure |
| P1 | must PASS: re-aligned `=` and a comment line | shape unchanged |

### Guard 6 — EU location sites

**Property.** Every location-valued `contains()` validation in `variables.tf`, and no other, is compared with the EU set.

**Assembly.** All `condition =` lines of `variables.tf` carrying `contains([…], X)`; the site list is an exact multiset, and anything unlisted that looks like a location is a failure. Limit kept from today: a condition split over several lines is not read (the multiset row reds if a listed site is split).

**Mutation matrix.**

| # | Mutation (fixture, and the real file on a copy) | Must red |
|---|---|---|
| 1 | `ash` added to the second site's list | canonical-set row |
| 2 | fourth site `contains(["ash"], var.backup_location)` | unlisted row |
| 3 | a listed site renamed, removed, commented out, or weakened with `\|\| var.location == "ash"` | multiset row |
| 4 | a listed site duplicated | multiset row |
| 5 | fourth site with an odd name and a Hetzner code (`contains(["hil"], var.spare)`) | unlisted row |
| 6 | dispatch: `tf_allowsets` prints nothing | multiset row |
| P1 | must PASS: `contains(["primary", "standby"], h.luks_monitor_profile)` | no change |

## Files to Edit

- `apps/web-platform/infra/kernel-currency.test.sh`
- `apps/web-platform/infra/fresh-boot-ready.test.sh`
- `apps/web-platform/infra/lb-weight-gate.test.sh`
- `apps/web-platform/infra/web-hosts-generic.test.sh`
- `tests/scripts/test-eu-location-allowset-parity.sh`

Files to Create: none (plan and spec files aside).

## Open Code-Review Overlap

None. #6027 and #8211 mention `lb-weight-gate.test.sh` for other concerns: acknowledged.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; a wrong assertion would red or falsely green a CI suite on the path that creates the hosts serving app.soleur.ai.
- **If this leaks, the user's data is exposed via:** no vector; no secret, credential or user data is read or written.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** test files only, no runtime artifact changes.
- `threshold: none, reason: the touched infra paths are test suites that no host, image or Terraform expression consumes`

## Observability

```yaml
liveness_signal:
  what: infra-validation and CI runs of the five suites
  cadence: every pull request and push that touches their inputs
  alert_target: red required check on the pull request
  configured_in: .github/workflows/infra-validation.yml
error_reporting:
  destination: CI job log (stderr of the suite)
  fail_loud: "[FATAL], GUARD FAIL or FAIL line and a non-zero exit"
failure_modes:
  - mode: a verdict helper stops counting
    detection: self-test exit 2, accounting identity exit 2
    alert_route: red check on the pull request
  - mode: a pinned text changes without its pin
    detection: the pin row prints the new value
    alert_route: red check on the pull request
logs:
  where: GitHub Actions job log
  retention: 90 days
discoverability_test:
  command: grep -rl "accounting: PASS" apps/web-platform/infra
  expected_output: "lb-weight-gate.test.sh"
```

## Domain Review

**Domains relevant:** none

No cross-domain implications detected: test-only infrastructure tooling change. No ADR or C4 change: no decision, actor, system or relationship changes.

## Operator Holds

- Hold: PR 13208 stays a draft (no ready, no auto-merge, no enqueue) until tracker 12931 records step 6 green, which is the owner's dispatch green AND the first later drift run showing exactly list (a). Test: a comment on issue 12931 records both. When lifted: rebase on main, re-run CI, re-check that no Terraform trigger hashes any of the five suites, read the plan and stop if it differs from list (a).

Ruled by CTO agent, 2026-11-30. The grammar has no `Gate:` kind for a tracker record, so the hold carries its test in words and no gate. The PR body uses "Ref #12659" and "Ref #9421" only. No production dispatch, plan-only or real, without the owner's typed go naming the exact command.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "re-check each item of #12659 (body AND its one comment) against main first" | Re-check table | mapped |
| 2 | "then fix only what is still open, limited to these five suites" | Implementation 1-5 | mapped |
| 3 | "PASS+FAIL==TOTAL accounting identity" | Implementation 3, Guard 4 | mapped |
| 4 | "pin each pool origin's name, address, enabled" | Implementation 4, Guard 5 | mapped |
| 5 | "require the second contains() argument to be var.location, var.registry_location or h.location" | Implementation 5, Guard 6 | mapped |
| 6 | "Every new assertion must be shown RED under a mutation" | Guard Contract, AC2 | mapped |
| 7 | "MIN_CASES floors must be re-measured" | AC3 | mapped |
| 8 | "If an item needs an OUT file, leave it open and list it" | Re-check table | mapped |
| 9 | "Record the hold in the plan under `## Operator Holds`" | Operator Holds | mapped |
| 10 | "PR body uses \"Ref #12659\" and \"Ref #9421\", no auto-close keywords" | AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Five suites (Files to Edit), Implementation 1-5 | asks 2-5 | asked |
| Directive multiset and bare-identifier rows (K3) | — | inferred — justification: without them a third conditional or a ternary is silently unrendered and K3 is vacuous |
| Unlisted-location row (E1) | — | inferred — justification: the asked narrowing alone makes a fourth EU site invisible, which reds today (CTO F3) |
| K1 `(` opener and lookahead terminator | — | inferred — justification: same regex; without them `$(reboot)` counts 0 and `reboot;reboot` counts 1 |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform/infra`, `tests/scripts`
- Planned files: 5 | Estimated changed lines: 100
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

1. The five suites pass with terraform present; `git diff --name-only origin/main...HEAD` lists only the five suites and `knowledge-base/**`.
2. Every Guard Contract row is executed and recorded with its landed mutation: RED rows red for the named reason, must-PASS rows green. Rows that edit the suite itself (Guards 3 and 4, dispatch rows) run on a copy at work time and are pasted into the PR body.
3. Floors equal the measured count: `MIN_CASES` in kernel-currency and web-hosts-generic, 75/26 in fresh-boot-ready, 685 in lb-weight-gate.
4. `bash scripts/guard-vacuity-floor.test.sh` (2 min) and `bash plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh` stay green locally with no count moved by this diff; `.claude/hooks/grep-q-pipe-guard.test.sh` (its `PJ_TRIPLES` census reads these suites) is green in CI. If one needs an edit outside the five suites, stop and take it to the CTO.
5. PR 13208 is a draft, the first line of its body is the merge-effect answer above, its body says Ref #12659 and Ref #9421, no auto-close keyword; #12659 gets a comment listing what stays open.

## Test Scenarios

The Guard Contract tables are the test scenarios. Run only the five suites and the two local meta suites of AC4; never the full battery.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or a placeholder fails `deepen-plan` Phase 4.6.
- A MIN_CASES conflict with PR 13169 in `web-hosts-generic.test.sh` is resolved at rebase by re-measuring, never by arithmetic.
- K2 pins the rendered arm, which carries the fixture DSN and host name: changing a fixture value in the `templatefile` call re-pins.
