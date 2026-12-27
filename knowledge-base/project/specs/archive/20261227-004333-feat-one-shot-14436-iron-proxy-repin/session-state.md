# Session State

run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-repin-20261226T205114Z

## Operator Constraints

- constraint: The broker flag stays off everywhere.
- constraint: Ask before any production write other than the merge itself, the mirror run is one.
- constraint: Use Ref, not Closes, for 11637 and 13946. Keep 14436 open.
- constraint: Route the scheduled-egress-injector-watch alert only after one scheduled check-in reads ok, as a later, separate PR.
- constraint: The host has 16 cores and is shared.
- ci-is-the-gate: CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261227-004333-2026-12-26-fix-egress-injector-watcher-advisory-rule-plan.md
- Status: complete (plan and deepen-plan, 2026-12-26)
- Errors: none
- Decisions:
  - The CTO agent ruled three open details: how a scan row is placed, what unknown severity means, and which split
    fields to print. See `decision-challenges.md`.
  - The scan report must be exactly one JSON document. A prototype let a fixable critical pass in a broken first one.
  - The pin does not move and the watcher still fails after this PR.
- Review fan-out: sized to a three-file change, not every available agent.

## Run notes

- The re-pin is held by CTO ruling 2026-12-26; this PR changes the watcher only. cto_spawns=2

## Work phase results (2026-12-26)

- Red run with only the page parameter added: 41 assertions failed, each on the behaviour it names, all of them new.
- Green run: 176 assertions, 0 failed. `MIN_TESTS` is 176.
- Mutations: every Guard 1, 2 and 3 row, each with its variants, 38 in all, run in scratch copies. The unmutated control
  was green, every edit landed, and every named case failed. Guard 3 row 7 printed `status=split_sum_mismatch`.
- Replay of the live advisory list and the saved scan: 0 open of 2 published; 2 critical, 55 high, 23 medium, 2 low,
  1 unknown; 58 gating, 15 in the binary and 43 in the base packages; `status=fail`.
- Identifier check: 0 of the 16 package names in the saved scan, and no real id, appear in the added lines.

## Review phase (2026-12-26, panel at 7febe3db75)

Eight seats returned: 0 P1 from the seven graded seats, and a map of 15 uncovered paths from the structural seat.

| Finding | Seats | Result |
|---|---|---|
| A report with no operating system name reads as clean | architecture, structural | fixed: `status=distro_unknown` |
| An unlisted `state` or empty `withdrawn_at` drops an open advisory | quality, security, simplicity, structural | fixed: only known non-live states, or a real withdrawal date, take a row out |
| The release date parser could print a traceback | security, pattern | fixed |
| Header text on ranges with only a lower bound | quality, security | fixed (text). Closing them is ruling 2: it is one of the two live shapes, and the fixed version decides |
| A lower-only range closes an advisory | history, structural | not changed: ruling 2, same reason |
| Eleven suite gaps (one cause per case, entry order, operators, scanner flags, versions in the leak check, medium) | test design | fixed; each has a mutation that now fails |
| Untrue suite comments; split check comment | quality, pattern | fixed |
| `count_parse_error` arm, unused import | simplicity | fixed |
| One print block for the three checks; inline the binary path; drop older leak blocks | simplicity | not changed: taste, and AC10 keeps the existing token assertions |
| `mirror_tag` not tied to `digest`; note in `cron-monitor-alerts.tf`; `image-cve-scan.sh` ignores fixable unknown | architecture, pattern | later PRs, to be listed on #14436 after the merge (AC12) |
| Missing or unlisted `fix.state` never gates | structural, security | not changed: plan Cut List, the scanner is pinned |
| Short page with a next link, `ignoredMatches`, related severities, duplicate keys, a disabled workflow | structural | not changed: each needs a change upstream or in this repository first |
| One platform of a two-platform image is scanned | structural | not changed: we ship only the amd64 binary, and the runner is amd64 |
| Database age | structural | not changed: Grype refuses an old database by default |
| An empty advisory list reads as clean (0 of 0) | structural | not changed: a project without advisories is a valid answer, and `ghsa_published_count=0` shows the drop from 2 |
| The scanner loses the binary's rows while the base packages remain | structural | not changed: no count tells that from a clean binary; comparing `cve_gating_binary` with a scan of the old pin is on the re-pin list for #14436 (AC12) |
| One-line workflow edits that skip the script | structural | not changed: outside this diff, and the workflow file is reviewed like any code |
| A filter in front of the counters is invisible | structural | fixed for the scan: the total comes straight from `.matches`. Not for advisories: an extra filter there needs an edit to this script, and the known edits are in the mutation list |
| Third copy of the binary path | architecture, pattern | not changed: plan Cut List, a moved path makes rows unclassified and fails |
| "Now run daily" and unsourced figures in the addendum | history | fixed |
| `image-cve-scan.sh` accepts a two-document report | pattern | later PR, same list on #14436 |

- Structural cause: several cases shared one failing exit code, so a silent cause could hide. One case per cause now.
- First fix commit `c1a9f38222`: 258 assertions, 0 failed; before the script change 7 failed, all on the three new
  behaviours. 64 of 64 mutations caught.

### Fix round 1 (four seats on `c1a9f38222`): 0 P1, 2 P2, 17 P3

- Fixed in the script: a `withdrawn_at` that is not a date no longer hides an advisory; a blank operating system name is
  refused; comments now say which advisories are lost; the header names the rows left out.
- Fixed in the suite: missing and blank system names, an unreadable release answer, a temporary path with special
  characters, extra scanner or API calls, and a version number in the summary line or step summary.
- Fixed in the records: this table (seven missing rows), the plan's heading, phase 3, Guard 3, failure modes, AC2, AC12.
- Not changed: `distro_unknown` prints no counts. Partial counts would read as a real scan.
- Result: 277 assertions, 0 failed. 71 of 71 mutations caught, control green.

### Verification pass (code quality and security on `fc07875740`): 0 P1, 0 P2, 6 P3

- Both seats report no wrong verdict and no leak. The three saved real scans give the same output as before the change.
- Corrected in the records only: three rows of this table, the plan's risk note and AC12.
- Not changed: only the start of `withdrawn_at` is checked as a date, so a damaged date from GitHub's API could still take
  an advisory out. The field is documented as a date or null, and the script before this PR accepted any value.
