# Tasks: correct the injector watcher's advisory rule and scan report

Plan: `knowledge-base/project/plans/2026-12-26-fix-egress-injector-watcher-advisory-rule-plan.md`
Issue: Ref #14436 (stays open). PR: #14769.

Scope is three files. The pin, the mirror, the Dockerfile, the fetch script and `apps/web-platform/` are not
touched. The watcher still fails after this PR, on fixable CVE findings.

## 1. Failing tests first (plan Phase 1)

- [ ] 1.1 Set the stub's advisories case to the exact URL with `?per_page=100`
- [ ] 1.2 Write a made-up `provenance.md` in `setup_fixture_env`; keep case (a) on the real file
- [ ] 1.3 Add type, locations and an unknown-severity row with no fix to the default scan fixture; update (d) and (d2)
- [ ] 1.4 Put the leak check and the one-summary-line check in `run_watch_case`
- [ ] 1.5 Add the advisory cases: live shapes at three pins, the closed batch, the open batch (14 rows)
- [ ] 1.6 Add the page and refusal cases; extend (g1)
- [ ] 1.7 Add the scan cases: split, unknown, placement, severity, malformed row, two documents; extend (g2)
- [ ] 1.8 Add only `?per_page=100` to the script, run the suite, and confirm each new case fails for its stated reason

## 2. Advisory rule (plan Phase 2)

- [ ] 2.1 Initialise `GHSA_PUBLISHED_COUNT` to `error`
- [ ] 2.2 Replace the unguarded jq count with the guarded Python rule
- [ ] 2.3 Test the raw row count before the open count; add `page_full` and `parse_error`
- [ ] 2.4 Print `ghsa_published_count` after `ghsa_open_count`

## 3. Scan report and gate (plan Phase 3)

- [ ] 3.1 Add the binary path constant; initialise the four new fields to `error`
- [ ] 3.2 Refuse a report that is not exactly one document
- [ ] 3.3 Extend the jq program and check its whole output line with one pattern
- [ ] 3.4 Add the independent checks, the wider gate and the new error-line fields
- [ ] 3.5 Add the summary fields and update the header comment

## 4. Audit addendum (plan Phase 4)

- [ ] 4.1 Add the dated blockquote under obligation 9: counts only, watcher still fails, re-pin held

## 5. Verify (plan Phase 5)

- [ ] 5.1 Run the suite to green and set `MIN_TESTS` to the reported count
- [ ] 5.2 Drive every Guard Contract mutation in a scratch copy of the tree; record results in `session-state.md`
- [ ] 5.3 Replay the live advisory list and the saved scan from the scratch directory
- [ ] 5.4 Run the targeted commands listed in the plan. CI's required checks run the full battery
- [ ] 5.5 Check AC1 to AC10

## 6. After merge

- [ ] 6.1 AC11: read the first run on the merged commit; `status=fail` is expected
- [ ] 6.2 AC12: comment on #14436 about the empty-scan gap; leave the issue open
