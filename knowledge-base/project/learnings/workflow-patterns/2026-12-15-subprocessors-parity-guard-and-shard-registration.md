---
title: Registering new scripts test suites and verifying live external URLs in public legal docs
date: 2026-12-15
category: workflow-patterns
tags: [ci, shard-manifest, affected-paths, legal-docs, parity-guard, screenshot-gate]
module: CI & Legal Corpus
component: development_workflow
problem_type: workflow_issue
symptoms:
  - registering a new suite in scripts/test-all.sh and ALWAYS_ON_SUITES fails suite-durations/shard-legs parity and always-on-ledger cap checks
  - copying third-party vendor DPA URLs from internal compliance-posture.md into public docs/legal/sub-processors.md propagates silent HTTP 404s
  - multi-violation bash test cases checked via single-line grep -qE collapse into asserting only one violation
  - adding a new Eleventy page carrying .page-hero without updating screenshot-gate-routes.json leaves FOUC/narrow-viewport coverage incomplete
resolution_type: workflow_improvement
root_cause: missing_workflow_step
severity: medium
---

# Registering new scripts test suites and verifying live external URLs in public legal docs

## Problem

While shipping Wave 3A-1 (`#4350`, `#14130`, PR `#14226`) — adding `docs/legal/sub-processors.md`, its Eleventy mirror at `/legal/sub-processors/`, and the `scripts/lint-subprocessors-parity.py` CI guard — review surfaced four distinct failure modes that recur whenever a PR adds a new `scripts/` guard suite alongside public legal docs:

1. **Shard manifest & always-on ledger coupling:** Adding `run_suite` calls in `scripts/test-all.sh` and appending them to `ALWAYS_ON_SUITES` in `scripts/lib/test-affected-paths.sh` trips `test-all-corpus-weight-budget.test.sh`, `test-all-fast-tier-budget.test.sh`, `scripts-shard-manifest.test.sh`, and `always-on-ledger.test.sh` unless the suite is edge-selected via `AFFECTED_<UPPER_LABEL>_PATHS` and tabled via `scripts/regenerate-shard-manifest.py`.
2. **Stale external DPA URLs inherited from internal tables:** Vendor links copied from `knowledge-base/legal/compliance-posture.md` (`github.com/customer-terms/customer-data-protection-agreement`) returned HTTP 404 live; only an explicit HTTP HEAD/GET check caught it before publication.
3. **Line-oriented `grep -qE` vacuity in compound bash test cases:** Packing multiple expected `FAIL:` lines into one fixture and asserting `patternA.*patternB|patternB` under `grep -qE` silently reduces to `patternB` alone because `grep` matches line-by-line, leaving `patternA` and bare `#N` regexes unasserted.
4. **Eleventy `.page-hero` critical-CSS gate coverage:** New pages inheriting `page.njk` / `.page-hero` must be registered in `plugins/soleur/docs/scripts/screenshot-gate-routes.json` (`cq-eleventy-critical-css-screenshot-gate`) and checked with `check-critical-css-coverage.mjs` + `screenshot-gate.mjs` + `check-stylesheet-swap.mjs`.

## Solution

1. **New `scripts/` guard suites:** Register in `scripts/test-all.sh`, add the runner to `REQUIRED_RUNNERS` in `scripts/lint-orphan-test-suites.sh`, wire edge-selected `AFFECTED_*_PATHS` (full import + data-file closure plus `scripts/lib/test-affected-paths.sh`) instead of `ALWAYS_ON_SUITES`, and run `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` so `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` stay in parity.
2. **Public legal URLs:** Live-check every outbound HTTPS URL (`curl -sSI -L`) before pinning `LEGAL_DOC_SHAS` and backfill verified URLs into `compliance-posture.md`.
3. **Atomic mutation test cases:** Give every regex/floor/status-class invariant its own `run_case` call (never pack multiple `FAIL:` lines behind one `grep -qE`) and pair `MIN_CASES` with zero slack + `[FATAL] accounting` conservation for `guard-vacuity-floor.test.sh` ARMs 1–10d.
4. **Eleventy docs pages:** Register every new `.page-hero` route in `screenshot-gate-routes.json`, `site.json` (`footerLegal`), and `llms.txt.njk`, and verify locally against the built `_site`.
