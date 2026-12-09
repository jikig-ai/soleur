---
title: "Bound bash whitespace pat_subst, order Sentry capture ahead of heartbeat globs, and park draft-only distribution copy"
date: 2026-12-08
category: workflow-patterns
module: apps/web-platform/infra, knowledge-base/marketing/distribution-content
tags: [bash, performance, luks-monitor, test-harness, distribution-content, parked, review]
issues: ["#13641", "#13702"]
---

# Learning: Bound bash whitespace pat_subst, order Sentry capture ahead of heartbeat globs, and park draft-only distribution copy

Ref #13641, Ref #13702, PR #13750. Three concrete traps surfaced during planning and the 12-seat review panel and are worth remembering for future infra and marketing PRs.

## 1. Unbounded bash `${body//[[:space:]]/}` is O(N²) under UTF-8

**What happened.** Normalizing `/internal/readyz` JSON with `body_c="${body//[[:space:]]/}"` takes `< 0.1 ms` on a ~300 B JSON payload, but on a misrouted 50–100 KB HTML error page under a UTF-8 locale, GNU bash's global pattern substitution exhibits quadratic CPU cost (`>1 s` per attempt, multiplied across 30 retry attempts).

**Fix & Prevention.** Slice to a safe upper bound before stripping whitespace (`body_c="${body:0:4096}"; body_c="${body_c//[[:space:]]/}"`) whenever normalizing HTTP response bodies in pure bash. Normal payloads stay intact with >10× headroom while misrouted pages fail closed in milliseconds.

## 2. Harness `curl` stub matching `*heartbeat*` on `"$*"` intercepts Sentry payloads

**What happened.** In `apps/web-platform/infra/workspaces-luks-harness.sh`, `$d/bin/curl` dispatched on `case "$*" in` with `*betterstack.test*|*heartbeat*)` ahead of `*/api/*/store/*)`. Because `"$*"` contains the `-d "$body"` JSON string, any Sentry drift event whose `reason` contains `"heartbeat"` (such as `heartbeat_push_failed`) matched `*heartbeat*` first, skipping `MON_SENTRY_BODY_FILE` capture and exiting with `MON_HB_PUSH_RC`.

**Fix & Prevention.** Place `*/api/*/store/*)` ahead of `*betterstack.test*|*heartbeat*)` in `$d/bin/curl`, and make optional stub env branches (`*SENTRY_DSN*`) use `if [ -n "${VAR:-}" ]; then ...; fi` rather than `[ -n ... ] && ...` so unset variables exit `0`.

## 3. Draft-only distribution files must use `status: parked` plus explicit pre-merge checks

**What happened.** `apps/web-platform/server/inngest/functions/content-promotion.ts` (`isReadyDraft`) auto-promotes any `status: draft` distribution file with declared channels and non-empty mapped sections to `status: scheduled` on the next daily cron run. Conversely, `plugins/soleur/test/distribution-content-format.test.ts` skips `status: parked` files.

**Fix & Prevention.** Hold operator-approval distribution drafts with `status: parked` and `publish_date: ""` (never `status: draft`), and run direct mechanical validation (`scripts/lint-distribution-content.sh`, `blog-jargon-scan.sh`, weighted X tweet lengths, heading checks, and `isReadyDraft(...) === false`) before merge.
