---
title: "EC-4 Art. 17/15 Erasure-Export Truthfulness, Single-Block HCL Regex Anchoring & Legal Section-Heading Grounding"
date: 2026-12-15
category: best-practices
tags: [cloudflare-workers, r2, gdpr, art-17, art-15, legal-drafting, hcl-guards, testing]
issue: 14053
related: [14038, 14053, 14236]
---

# EC-4 Art. 17/15 Erasure-Export Truthfulness, Single-Block HCL Regex Anchoring & Legal Section-Heading Grounding

## Context

During PR `#14236` (`ADR-344` Gate 2 closeout, `EC-4` Worker privacy contract, and pre-Gate-3 `L1a` counsel-ready legal package), our 18-seat review panel and targeted fix rounds surfaced three recurring engineering/compliance defect classes that were caught and fixed before merge.

## Key Learnings

### 1. Never Short-Circuit Art. 15 DSAR Export on an Art. 17 Tombstone

Because `purgeTenantArtifacts()` installs the erased-tenant tombstone **first** (Dekker ordering to block concurrent queue writes) and sweeps R2 **second** (bounded by `PURGE_DEFAULT_MAX_PAGES` to stay under Cloudflare Workers' 1,000-subrequest limit), a partial purge (`503 art17_purge_incomplete`) leaves a live tombstone alongside surviving tenant R2 objects.

- **Failure mode:** Having `exportTenantManifest()` return `{ erased: true, artifacts: [] }` immediately when `isTenantErased() === true` silently hides surviving R2 objects and issues a false erasure attestation.
- **Pattern:** Always scan R2 prefixes even when `erasedBefore === true` so surviving objects are truthfully returned, and run a Dekker post-scan `isTenantErased()` check (`erased = erasedBefore || erasedAfter`). Preserve any existing valid unexpired tombstone on retry so idempotent retries never reset the 30-day Art. 5(1)(e) R2 lifecycle `Age` timer.

### 2. Grep Published `docs/legal/*` Headings Before Drafting Lockstep Redlines

Drafting proposed section insertions for `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` from memory collided with existing subsections (`privacy-policy.md §4.17`/`§4.18` already existed), swapped `gdpr-policy.md §8` (Retention) vs `§10` (RoPA), and missed a direct contradiction at `data-protection-disclosure.md §10.3(e)` (`"no persistent user data is stored by Cloudflare"`).

- **Pattern:** Before authoring any staged legal redline draft, run `grep -nE '^##+ ' docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and grep the target vendor name across all three files so every proposed subsection number and every contradictory clause is anchored to the current tree.

### 3. Bound Multi-Line HCL Parity Regexes Against Crossing Sibling Rule Blocks

A TS-to-Terraform parity assertion using `id = "erased-tenants-30d"[\s\S]*?max_age = 2592000` is vacuous when a sibling rule (`forensic-transcripts-30d`) also carries `max_age = 2592000`: widening `erased-tenants-30d` to `7776000` still matches across `}, { id = "forensic-transcripts-30d"`.

- **Pattern:** Exclude the next block's delimiter (`(?:(?!\bid\s*=)[\s\S])*?`) AND include an inline negative mutation control (`expect(tfText.replace("max_age = 2592000", "max_age = 7776000")).not.toMatch(erasedRuleRe)`) in the same test.

## Session Errors

1. **`cf-adapters.ts` overlapping `edit_file` batch targets (`checkAndRecordNonce`).**
   **Prevention:** Include one distinguishing surrounding line when batching multiple edits to the same function family.
2. **`lint-infra-no-human-steps.py` invoked on register files outside default `SCAN_DIRS`.**
   **Prevention:** Pass only newly authored or in-scope engineering/runbook/draft files (not historical legal registers outside `SCAN_DIRS`).
3. **`markdownlint` MD022/MD032 blank-line errors on 4 newly generated legal markdown drafts.**
   **Prevention:** Always include blank lines before/after every Markdown heading and list, and run `./node_modules/.bin/markdownlint` on all new `.md` files before the first commit.
4. **`review-scan-gate.sh` invoked with `--base`/`--range` instead of positional file paths.**
   **Prevention:** Pass `git -c core.quotePath=false diff --name-only origin/main...HEAD` as positional arguments to `review-scan-gate.sh`.
5. **`sha256HexString` import path and `buildArtifactKey` positional argument mismatch during fix round.**
   **Prevention:** Read function signatures and exports in `compounding-pipeline.ts` before adding new call sites in `index.ts`.
6. **Test fixture mismatches (`FakeWorkflowStep`, `getRunStatus`, `payload_too_large` vs `envelope_too_large`).**
   **Prevention:** Verify exported helper names in `worker/test/helpers.ts` and `readCapped` error codes in `contracts.ts` before writing new tests.
7. **Unbounded `[\s\S]*?` in `erasedRuleRe` crossed HCL rule block boundaries.**
   **Prevention:** Pair every multi-line structural regex with a negative lookahead on the block delimiter and an inline negative mutation control.
8. **Path lookup miss for `technical-ruling-gate.sh`.**
   **Prevention:** Resolve script paths from the installed `${CLAUDE_PLUGIN_ROOT}` or repo tree before chaining commands.
9. **Ungrounded `docs/legal/*` section numbers in initial `L1a` lockstep draft and short-circuited `exportTenantManifest` over incomplete purges.**
   **Prevention:** Grep live `docs/legal/*` headings and vendor mentions before writing redline drafts, and always audit Art. 15 export behavior under partial Art. 17 failure states.
