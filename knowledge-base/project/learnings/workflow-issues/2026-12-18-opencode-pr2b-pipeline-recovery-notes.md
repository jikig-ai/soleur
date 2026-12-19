---
title: OpenCode PR 2b pipeline recovery notes
date: 2026-12-18
category: workflow-issues
tags: [opencode, one-shot, pipeline, webhook, recovery]
---

# OpenCode PR 2b pipeline recovery notes

## Problem

The first PR 2b planning attempt produced several harness and invocation errors before any product code was written. Recording the exact recovery prevents a resumed session from repeating them or claiming that a failed child supplied review coverage.

## Session Errors

1. **The general planning subagent stopped on the OpenCode Go monthly usage limit.** No plan artifact existed afterward. Recovery: continued orchestration in the parent and used specialized research/discovery agents, which completed successfully. Prevention: do not claim the failed general child performed planning or independent review; use specialized agents for large catalog and C4 reads rather than loading them into the parent context.
2. **`completion-floor.sh --phase 0d` exited 2 with `missing=unknown-phase`.** The script accepts only `plan`, `work`, `review`, `qa`, `ship`, and `postmerge`. Recovery: treated the call as an invocation error, not a failed artifact gate. Prevention: run the floor only at its documented phases.
3. **The first capacity probe used a plugin-root path for `test-all.sh` and exited 127.** The runner is the repository-root `scripts/test-all.sh`, not a plugin-root script. Recovery: invoked the repository-root path. Prevention: resolve runner paths from the repository rather than assuming every helper lives under the plugin root.
4. **A ledger inspection script raised `KeyError: 'rows'`.** `scripts/encryption-posture-ledger.json` stores connection entries under the top-level `connections` key, not `rows`. Recovery: inspected the top-level keys and read `connections`. Prevention: inspect the JSON shape before selecting a collection key.
5. **Two read calls used incorrect paths.** One duplicated the worktree prefix in a plan path; another looked for `host-image-coherence-preflight.sh` at the repository root. Recovery: used the repo-relative plan path and located the preflight at `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`. Prevention: resolve paths from the repository root and verify them with Glob before reading.
6. **`markdownlint` was not on PATH and no `node_modules/.bin/markdownlint*` matched.** Recovery: did not claim a markdownlint pass; Guard Contract and infrastructure lints ran independently. Prevention: locate the project-owned lint binary or leave the check explicitly unrun for CI.
7. **Both `sentry-issue.sh --help` and the Doppler-wrapped `betterstack-query.sh --help` returned `unknown flag: --help`.** Recovery: read the scripts' usage headers instead of retrying the unsupported flag. Prevention: treat help-flag refusal as an invocation-shape fact, not as missing capability.
8. **The Sentry host-events query returned HTTP 410 because the transactions/discover/events datasets moved.** Recovery: did not claim Sentry proof; used the existing Better Stack no-SSH channel instead, which returned 34 post-merge health rows containing bastion `10.0.1.70` in `peer_sessions` (16:43:51 through 21:14:37 UTC). Prevention: record the failed channel and use holder-specific evidence from a working telemetry source.
9. **The `hcloud` executable was absent when the stock check was attempted.** Recovery: used the repository's pinned read-only Hetzner API helper with the token on curl's stdin config, confirming web-1 `cx33`/`hel1` unavailable and web-2 `cpx22`/`hel1` available without installing software or printing the token. Prevention: use the existing API helper before treating a missing CLI as missing evidence.
10. **`technical-ruling-gate.sh --branch` rejected the three carried-forward rows for `bad-ruling-shape`.** Recovery: rewrote them as `Ruled by CTO agent, <date>: <decision> - <rationale>` and re-ran the gate to PASS over 12 rows. Prevention: keep the date immediately followed by a colon, with no parenthetical before it.
11. **A later gate run rejected two clarification rows for the same date-parenthetical shape and three `user-challenge` classes for `bad-class`.** Recovery: removed the parentheticals and used scoped `operator (brand)` / `operator (scope)` classes; the gate then passed over 22 rows. Prevention: plan-review `user-challenge` is a routing label, not a valid decision-ledger class.
12. **A plan read repeated the worktree prefix and returned file-not-found.** Recovery: re-read using the single repo-relative path. Prevention: keep one canonical worktree prefix and do not concatenate it with an already absolute path.
13. **Both deterministic review-scan copies returned `refuse`.** The plugin-root and checked-out gates scanned the same existing 18-file scope, reported 70 finding rows, and marked `scripts/test-all.sh` unscannable because host load exceeded the timeout ceiling. Recovery: recorded both receipts in `session-state.md`; made no zero-finding or clean-SAST claim and did not classify the rows as new or pre-existing without a baseline comparison. Prevention: treat `refuse`, timeout, and unscannable rows as failed evidence, rerun only when load permits, and classify findings before any future implementation.
14. **The rewritten decision table and whitespace check failed.** `technical-ruling-gate.sh` rejected a row containing the literal `||` readiness command as a fourth table cell, and the strict whitespace check flagged Markdown hard-break spaces. Recovery: removed the shell operator from that table cell while preserving the full invocation in the plan, stripped the trailing spaces, and reran the gates. Prevention: keep literal pipes out of decision-table command cells and run the table/whitespace checks after every rewrite.
15. **The pushed draft's aggregate `test` check failed, and the push printed a Dependabot warning.** Run `50516212677` job `155873280699` showed `DRAFT_LIGHT=true`, four skipped heavy legs, and `draft: full battery owed at ready`; every other completed check passed or skipped and both production `apply` jobs skipped. Recovery: classified the red as the intentional draft-light verdict, not a product regression, and kept the PR draft under the operator HOLD rather than marking it ready to clear the check. The nine Dependabot alerts were read and confirmed pre-existing in unchanged `apps/web-platform/package-lock.json` and `plugins/soleur/skills/pencil-setup/scripts/pen-cli/package-lock.json`; they already have alert tracking, so no duplicate issue or out-of-scope dependency edit was made. Prevention: read the aggregate job's env and log tail before classifying a red check, and classify push warnings by manifest path before proceeding.

## Recovery Contract

- Keep failed-child errors in `session-state.md` and the run-health ledger.
- Use specialized subagents for bounded research and review; do not silently convert a failed independent review into an inline success claim.
- Preserve settled rulings unless new evidence or an operator scope decision requires an explicit CTO re-scope; mark superseded rulings as historical rather than silently treating them as implementation authority.
