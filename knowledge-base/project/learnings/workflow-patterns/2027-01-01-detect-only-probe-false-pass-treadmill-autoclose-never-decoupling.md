---
title: "Detect-only followthrough probes cannot promise zero false-PASS — decouple the PASS signal from auto-close (autoclose=never)"
date: 2027-01-01
category: workflow-patterns
module: soleur-plugin
tags:
  - followthrough
  - detect-only-probes
  - false-pass
  - autoclose-never
  - sweeper
  - regulated-data
  - compound
related_issues:
  - 15093
  - 15094
  - 15095
---

# Learning: Detect-Only Followthrough Probes Cannot Promise Zero False-PASS — Decouple the PASS Signal From Auto-Close

## Problem

PR #15103 landed detect-only follow-through probe scripts for two regulated-data trackers (#15094: mangled LinkedIn mention markup in the captured POST wire body; #15095: silent-2xx fetch-filter differential) plus the sweeper machinery that consumes their exit codes. The escalated 12-seat review panel was asked to certify an absolute bar: exit 0 must mean the defect is truly cured, because the sweeper auto-closes the tracker on exit 0.

Five fix rounds demonstrated the bar is unattainable for recognizer-based probes. Every recognition layer has an evasion shape:

- textual/vocabulary recognizers (claim-shaped strings in the wrong arm),
- behavioral differentials (rc-only partial cures that leave the defect live but exit 0),
- file-content and inherited-variable channels,
- harness-literal presence checks,
- error-vocabulary false success signals.

Crucially, several evasion shapes are non-adversarial: they arise from ordinary fix styles (an rc-only check, a partial cure, a refactor that renames the detected string). Hardening the recognizer per shape is a treadmill with no endpoint — each round's patch invented new false-0 classes that the next round demonstrated.

## Solution

Two-part endgame, both landed in PR #15103:

1. **Contract narrowing (probe side).** Exit 0 now requires positive behavioral evidence, not the absence of bad signals: an adequate-cure demonstration must read 0 (a properly escaped mention wire body; a valid post_urn-keyed API response), textual limbs never reach 0 on their own, non-valid-arm content is gated (claim-shaped → 5, unrecognized non-empty → 3, only empty/error-shaped leaves 0 reachable), and unrecognized conditions fail safe (never 0). Verified by a second verifier seat across 113 fixture runs: 4 intended rc=0 controls, 46× rc=3, 63× rc=5, unexpected-0 count 0.

2. **PASS/auto-close decoupling (sweeper side) — the systemic fix.** `scripts/sweep-followthroughs.sh` gained an optional per-directive `autoclose=auto|never` attribute (default `auto`; unrecognized value → `never` + loud log, fail-safe). Under `autoclose=never`, exit 0 posts a human-closure comment (PASS evidence recorded; a human closes the tracker) instead of closing the issue. The escalated panel ruled 11/12 that for regulated-data trackers exit 0 must not auto-close — humans always close; exit 0 remains a strong PASS evidence signal. Both trackers were enrolled with `autoclose=never`. The directive suite (`plugins/soleur/test/ship-followthrough-directive.test.sh`, assertions 6–8) pins parsing, the DRY_RUN mechanics (rc=0 → "would comment" under never vs "would close" under default), and the fail-safe validation, all mutation-proven.

## Key Insight

For regulated-data trackers, a probe's exit 0 is evidence, not authorization. Recognition can always be evaded — including by honest, ordinary fixes — so closure must remain a human act. Decouple the signal (exit code) from the action (auto-close) with an explicit per-directive attribute instead of trying to harden the recognizer: recognizer hardening has no endpoint, but the decoupling does.

## Session Errors

1. **False all-rc=0 scare from command-substitution ordering** — Recovery: re-ran with rc captured immediately after the probe, before any `$(...)`; fixtures showed their true codes. Prevention: capture `rc=$?` on the line immediately after the probe invocation, never in the same command as a substitution.
2. **SIGPIPE rc=141 when piping probe output to `head`** — Recovery: redirected probe output to a file, then read the file. Prevention: never pipe a probe whose exit code matters into `head`/`tail`; redirect to a file first.
3. **Missing fixture path read as rc=3 (missing-target behavior)** — Recovery: `ls` the fixture before running; rc=3 means target missing, not a verdict. Prevention: verify fixture existence first; treat rc=3 as a harness error, not a probe result.
4. **Diff over a moving origin/main picked another session's file** — Recovery: re-ran with exact paths after fetching. Prevention: origin/main advances under concurrent sessions; use exact paths, never `head -1` over a moving diff.
5. **Scan-gate reruns refused under load >12; 31 findings pre-existing in test-all.sh** — Recovery: verified the findings are identical on origin/main with zero in PR hunks; disclosed as wontfix. Prevention: check pre-existence against origin/main before treating scan findings as PR-caused.
6. **INDEX-SHAPE/INDEX-BLOCK grammar findings** — Recovery: root-caused as a git `-U0` diff-alignment artifact; the derive reads the file and works. Prevention: when a diff-derived check fires on inserted blocks, verify against file content before treating it as a defect.
7. **`test-all.sh --affected` degraded to FULL; local full run locked by a sibling worktree** — Recovery: substitute evidence (every changed suite run directly + CI full matrix at ready). Prevention: on runner-changing PRs expect the AFFECTED_FALLBACK; do not override with SOLEUR_ALLOW_FULL_GATE=1.
8. **Vibe-harness tooling path/format errors** (ruling-gate location, ruling-cell format, seat-liveness invocation, key-arg scripts, gate rc read through a pipe) — Recovery: corrected per each tool's usage text. Prevention: read the tool's usage/header before invoking; never read a gate's exit code through a pipe.
9. **Verifier-1 NEEDS WORK (P1 vocabulary-bound veto, P2 arm-revealing stubs)** — Recovery: round-5 changes (non-valid-arm content gate; byte-identical stubs with per-arm cwd); verifier-2 PASS. Prevention: stubs must be byte-identical across arms with only cwd differing; claim-shaped content in a non-valid arm must not read 0.
10. **CTO spawn capacity exhausted (2/2)** — Recovery: lead rulings applying the binding panel rows recorded in session-state.md and fix-round summaries. Prevention: record rulings in the spec's decision log when the ruling agent is unavailable; do not spawn past capacity.
11. **Escalated-panel dissent (one seat ruled to keep auto-close)** — Recovery: contradicted by non-adversarial demonstrations from git-history, code-quality, data-integrity, structural-enum, architecture, and semgrep seats; resolved by lead ruling 11/12 and implemented as the opt-in attribute. Prevention: when a panel dissents on a safety property, demand a non-adversarial reproduction before accepting the dissent; adversarial-only residuals do not justify keeping an unsafe default.
12. **GitHub API EOF under load; git fetch stalling** — Recovery: retried the API call; fetched with `-c http.version=HTTP/1.1`. Prevention: treat EOF as transient and retry; use HTTP/1.1 for fetch in this environment.
13. **Weight-row "stale floor" P3 recurred** — Recovery: gates are authoritative (regeneration byte-identical, weight-drift ALL PASS, corpus-weight-budget 15/15); floors are minimums, not wall-cost measurements; documented, no issue filed. Prevention: when a floor-looking number recurs, check the authoritative drift/budget gates before filing.

## Cross-References

- PR #15103 (probes + sweeper decoupling + LIA/gdpr-policy entries); trackers #15093, #15094, #15095
- `knowledge-base/engineering/operations/runbooks/followthrough-convention.md` (autoclose attribute documentation)
- `scripts/sweep-followthroughs.sh`, `scripts/followthroughs/linkedin-escape-little-text-15094.sh`, `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh`
- Escalated panel + verification records: `.soleur/runs/feat-one-shot-probes-lia-gdpr-15093-20261231T235652Z/` (gitignored); committed record in the archived spec `knowledge-base/project/specs/archive/20270101-072737-feat-one-shot-probes-lia-gdpr-15093/session-state.md`

## Documented Follow-Up (no issue filed, per wg-defer-only-after-inline-triage)

No ADR yet records the extract-and-eval probe architecture / positive-evidence contract (esc-architecture P3). This learning file is the in-place documentation; a future ADR via `soleur:architecture` is the natural home if the pattern spreads to more trackers.
