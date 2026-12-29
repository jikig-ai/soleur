---
title: "feat(provider-skills): gate check-updates on scoped content diff, pin scan_allowlist by rule+line, and disclose CLI hydrate GitHub egress"
type: feat
date: 2026-12-14
slug: feat-provider-skills-sync-diff-rule-line-pins-legal-egress
branch: feat-one-shot-provider-skills-14066-14094-14067
issue: 14066
closes: [14066, 14094, 14067, 14151]
priority: p2-medium
domain: [engineering, legal]
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(provider-skills): gate check-updates on scoped content diff, pin scan_allowlist by rule+line, and disclose CLI hydrate GitHub egress

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present` — applies only to `apps/web-platform/lib/legal/legal-doc-shas.ts`, a pure TypeScript constant file with no React/UI edits)

## Overview

In one PR (as requested), implement and resolve three tightly coupled `provider-skills` issues — **#14066**, **#14094** (including all three issue comments), and **#14067** (including the PR #14117 auto-selection widening comment and `LCA-2` hygiene) — and close **#14151** (the open operator priority-decision issue asking whether to move `#14066` and `#14094` ahead of `Post-MVP / Later`, answered by scheduling both now):

1. **#14066 (Scoped diff + `modified_count` + staleness refresh in `check-updates`):** Extract `checkProviderUpdates` and `checkSingleProviderUpdate` out of `runCli` with injectable `fetchImpl`, `scanScriptPath`, and `nowDate`; consolidate `isProviderKeptPath` and `verifyArchiveLicenseAndNotice`; add a fail-closed GitHub Compare API fast-path (`files.length < 300` and `total_commits < 250`) plus a raw-tarball SHA-256 fallback diff executed *before* hydration/scanning; emit `modified_count` (`+<added> / ~<modified> / -<removed>`) in `report.json` and `.github/workflows/scheduled-provider-skills-sync.yml`; classify zero-scoped-diff monorepo commits as `unchanged` unless `computeDaysStale(last_verified, nowDate) >= STALENESS_REFRESH_DAYS` (`21` days — refreshing both `headSha === commit_sha` and zero-diff `headSha !== commit_sha` before `stale_warn` fires at `> 30` days).
2. **#14094 (Rule + matched-line `scan_allowlist` v2 schema, tripwires, `foreign_license_marker`, REVIEW visibility, PR body findings):** Bump `providers.lock.json` to `schema_version: 2`, clean-migrate all 50 existing allowlist entries across all 6 providers (`cloudflare` 9, `aws-core` 4, `google-cloud` 6, `azure` 23, `terraform` 2, `vercel` 6) to flat `{ path, rule_id, line_sha256, reason }` tuples (rejecting legacy `content_sha256`/`rule_ids` and `check-failed`), fix three verified line-number bugs in `skill-security-scan/scripts/check-{codeexec,prompt-injection,telemetry-surface}.sh` so every scanner finding hashes the exact full raw line (defeating column->200 bypasses), honor the same unified `scan_allowlist` in `verifyHydratedPack` for post-strip tripwires (`tripwire:<strip_rule_id>:<tripwire_id>`, global `matchAll`) and narrow single-line false-positive `foreign_license_marker` entries (with mandatory CLO Conditions F1–F5 enforced fail-closed), keep `REVIEW` findings report-only with optional pinning so `report.json` and the sync PR body prominently separate new/unpinned `REVIEW` findings (with `path:line`, `rule_id`, `line_sha256`, and sanitized snippet) from pinned ones, and amend `ADR-347` (`Amendment 2026-12-14 (5)`).
3. **#14067 (Legal disclosure of local CLI `sync-providers.mjs hydrate` GitHub egress + `LCA-2` hygiene):** Apply CLO-approved wording in lockstep across `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and their three Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`) — updating `**Last Updated:**`, mirror hero `<p>`, `privacy-policy` §4.1 & §10, `gdpr-policy` §2.1, §6 ¶1, & §6 "Other services", and `data-protection-disclosure` §3.1(e), §4.3, & §9.1(b) without copying `#13310`'s "never runs automatically" claim — re-pin `LEGAL_DOC_SHAS` in `apps/web-platform/lib/legal/legal-doc-shas.ts`, add a merge-conditioned dated correction note + inline supersession marker + updated `Legal Documents` dates in `knowledge-base/legal/compliance-posture.md`, and remove hardcoded `25`/`29` skill counts from `plugins/soleur/NOTICE` and `plugins/soleur/skills/provider-skills/SKILL.md` (`LCA-2`, leaving `SKILL.md` `description:` and `ITEM7_LEAD` `16 at the pin` untouched).

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue states verified live (`gh issue view`):** `#14066` (`OPEN`), `#14094` (`OPEN`, 3 comments verified), `#14067` (`OPEN`, 1 PR #14117 comment verified), `#14151` (`OPEN`, 1 triage comment verified). None are closed by an existing merged PR.
- **Collision pre-check (`collision-precheck.sh`):** The only open PR naming `#14066`, `#14094`, or `#14067` is this branch's own draft PR `#14183`. No competing PR exists.
- **Codebase state at HEAD:** `plugins/soleur/providers.lock.json` currently has **6** providers (`cloudflare`, `aws-core`, `google-cloud`, `azure`, `terraform`, `vercel` — 50 `scan_allowlist` entries total, up from the 19 noted when `#14094` was originally opened). All 6 legal files (`docs/legal/*` + `plugins/soleur/docs/pages/legal/*`) still state the closed list of three local CLI outbound requests from `#13310` (`be2f9ce076`). `ADR-347` already has four amendments (Amendments 1–4); this PR adds Amendment 5 (`2026-12-14 (5)`), never reversing any ADR-347 core trust-boundary decision.
- **Scanner script line-number discovery (verified in `plugins/soleur/skills/skill-security-scan/scripts/`):**
  - `check-codeexec.sh:19` drops closing-fence lines (`if (in_block) { in_block=0; next }` without `print ""`), shifting every subsequent line number by `-1` per fence block.
  - `check-prompt-injection.sh:17-24` writes `$tmp.fm` and `$tmp.body` without blank placeholder lines for the inactive section or `---` delimiters, shifting frontmatter lines by `-1` and body lines by the full frontmatter height.
  - `check-telemetry-surface.sh:114-121` passes `-n` to `grep -niE` (emitting `<line>:<rest>`), then discards the line number and emits `"0"` for every `outbound-beacon` finding.
  - `plugins/soleur/skills/skill-security-scan/references/rules/manifest.yaml` hashes only `references/*` (not `scripts/*`), so fixing these three scripts does not trigger rule-pack tamper self-defense.
- **Legal mirror drift discovery (verified via `scripts/lint-legal-mirror-drift-baseline.sh` and `scripts/lib/legal-normalise.sh`):**
  - `**Last Updated:**` is currently byte-identical between canonical and mirror across all three edited documents (`privacy-policy`, `gdpr-policy`, `data-protection-disclosure`). Prepending `**Last Updated:** December 14, 2026` identically in both canonical and mirror AND updating the mirror hero `<p>Effective February 20, 2026 | Last Updated December 14, 2026</p>` passes BOTH `lint-legal-mirror-drift-baseline.sh` (0 new drift lines) and `apps/web-platform/test/legal-doc-consistency.test.ts:175-206`.
  - Extra stale paragraph caught by CLO: `docs/legal/gdpr-policy.md` §6 ¶1 (line 622 canonical / line 620 mirror) also asserted the closed list of three user-started requests and must be updated in lockstep.
- **Workflow & guard pins discovered:**
  - `scripts/lint-bot-synthetic-completeness.sh:129` carries an exact SHA-256 pin (`651c95bec80c...`) for `.github/workflows/scheduled-provider-skills-sync.yml` and MUST be updated in the same PR.
  - `plugins/soleur/test/provider-skills.test.ts:2726-2765` parses `.github/workflows/scheduled-provider-skills-sync.yml` live for `case "$reason" in` and the `reason="$(printf '%s' "$raw_reason" | tr ... | cut -c1-N)"` sanitizer line — both must stay intact.
  - `plugins/soleur/test/provider-skills.test.ts:2918` exact-pins `ITEM7_LEAD` (`16 at the pin`) in `SKILL.md:74` — leave untouched.
  - `plugins/soleur/skills/provider-skills/SKILL.md:3` `description:` is 18 words, pinned in `provider-skills.test.ts:1484,1617-1620`, and counted against `SKILL_DESCRIPTION_WORD_BUDGET = 2605` in `components.test.ts` (21-word headroom) — **not edited** (budget untouched).

### Property List & Cut List (Phase 0.6b)

**Property List (discrete observable outcomes):**

1. `check-updates` exposes injectable `checkProviderUpdates` / `checkSingleProviderUpdate` seams and computes exact scoped `added_count`, `modified_count`, and `removed_count` in `report.json` and the sync PR body.
2. Zero-scoped-diff upstream monorepo commits are classified as `unchanged` unless `daysStale >= 21` (pre-30d staleness refresh window), in which case both `headSha === commit_sha` and zero-diff `headSha !== commit_sha` refresh `last_verified` after full verify+scan.
3. Every `scan_allowlist` entry pins `(path, rule_id, line_sha256)` over the exact matched line (never whole-file `content_sha256`), so unrelated edits in an allowlisted file do not invalidate the pin while any 1-byte change to a matched line or any new matched line fails closed.
4. Post-strip tripwires (`HEADING_STRIP_RULES`) and narrow single-line false-positive `foreign_license_marker` hits honor the same `scan_allowlist` with exhaustive multi-hit evaluation (never first-hit shadowing) while keeping structural/license-declaration failures strictly non-allowlistable and enforcing CLO+ADR-347 citations in `validateLockfile`.
5. `REVIEW` findings remain report-only with optional rule+line pinning, and the weekly sync PR body (and blocked alert issue) displays sanitized `path:line`, `rule_id`, `line_sha256` prefix, and snippet for new/unpinned findings.
6. All three canonical legal notices (`privacy-policy`, `gdpr-policy`, `data-protection-disclosure`), their three Eleventy mirrors, `LEGAL_DOC_SHAS`, and `compliance-posture.md` accurately disclose local CLI `sync-providers.mjs hydrate` (`github.com` / `codeload.github.com`, direct user or first-use agent invocation after provider/project-file match subject to harness shell approval, zero Hosted Concierge runtime egress), and `NOTICE` / `SKILL.md` drop hardcoded `25`/`29` skill counts.

**Cut List (mechanisms cut before design):**

- Separate `tripwire_allowlist` / `license_allowlist` lockfile fields → Property 4 → covered by one unified `scan_allowlist` field with explicit `rule_id` (`tripwire:*`, `foreign_license_marker`, scanner rule IDs) (CTO T1.4; `#14094` comment 1).
- Advisory `line` field inside `providers.lock.json` `scan_allowlist` entries → Property 3 → omitted because line numbers shift on unrelated edits and `line_sha256` already binds exact line content (CTO T1.3).
- Dual v1+v2 `scan_allowlist` compatibility layer → Property 3 → cut in favor of clean `schema_version: 2` migration because lockfile and hydrator ship atomically in one repo (CTO T1.1, T1.2).
- Blocking unpinned `REVIEW` findings in `check-updates --scan` → Property 5 → cut in favor of report-only + optional pinning + prominent PR-body rendering because `ci/provider-skills-sync` never auto-merges and >100 benign `REVIEW` lines exist across the 6 packs (CTO T1.5).

### Applicable Institutional Learnings

- `knowledge-base/project/learnings/2026-12-12-provider-skills-sandbox-scanner-and-workflow-hardening.md`: workflow edits must re-pin `scripts/lint-bot-synthetic-completeness.sh`; run `SKILL_SECURITY_SCAN_OFFLINE=1` with real `run-scan.sh` output shapes in stubs (never synthetic shapes that miss `check-failed`).
- `knowledge-base/project/learnings/2026-12-13-every-tripwire-fix-closed-the-instance-and-the-next-round-found-its-siblings.md`: enumerate every form/arm explicitly, benchmark regexes for linear time, run local `verify --scan` with `SKILL_SECURITY_SCAN_OFFLINE=1` and `--jobs 8`.
- `knowledge-base/project/learnings/2026-12-14-a-heuristic-license-detector-reopened-its-class-every-round-until-a-measured-canonical-form-replaced-it.md`: accept only a strict canonical allowlistable form and fail closed on everything else; keep CLI tests network-sealed via `deps`; run `python3 plugins/soleur/scripts/format-lint-gate.py check` before pushing.
- `knowledge-base/project/learnings/2026-05-29-legal-doc-triple-lockstep-and-rpc-grants-invoker-before-definer.md`: canonical `docs/legal/*`, Eleventy mirror `plugins/soleur/docs/pages/legal/*`, and `LEGAL_DOC_SHAS` must move in strict lockstep.

## Problem Statement

1. **Noisy sync PRs & blind in-place edits (#14066):** `sync-providers.mjs check-updates` short-circuits only when repo-wide `headSha === p.commit_sha`, opening human-reviewed sync PRs on unrelated monorepo commits (e.g., `aws-startup-advisor` commits in `aws/agent-toolkit-for-aws`) that bust the Concierge Docker bake cache and trigger ~71 MB CLI re-hydrations. Meanwhile, parsing the previous tarball with `pathsOnly: true` reports only `+<added> / -<removed>`, hiding in-place markdown rewrites (`+0 / -0`).
2. **Whole-file `scan_allowlist` fragility & missing narrow clearances (#14094):** All 50 `scan_allowlist` entries in `providers.lock.json` pin whole-file `content_sha256`. Any 1-byte upstream edit to an allowlisted file (such as high-churn `azure` or `google-cloud` docs) invalidates the pin and blocks weekly syncs. Furthermore, neither post-strip tripwires nor `foreign_license_marker` have a rule+line exemption path, `REVIEW` findings cannot be pinned to distinguish new vs known findings, and the weekly sync PR body reports counts only rather than matched rule + line details. Finally, three scanner category scripts (`check-codeexec.sh`, `check-prompt-injection.sh`, `check-telemetry-surface.sh`) emit shifted or zero line numbers, which would break exact line hashing if left unfixed.
3. **Closed-list legal contradiction & hardcoded count drift (#14067):** All three canonical legal notices and their three Eleventy mirrors assert a closed list of three strictly user-started Plugin CLI outbound requests (`#13310`), contradicting local CLI `sync-providers.mjs hydrate` (`github.com` / `codeload.github.com`, widened by PR #14117's and PR #14166's project-file auto-selection in `provider-skills/SKILL.md`). `compliance-posture.md` still carries Ref #14051's "no `docs/legal/` changes required" clause, and `NOTICE` / `SKILL.md` still hardcode `25` / `29` skill counts (`LCA-2`).

## Proposed Solution & Technical Approach

### Part A — Scanner Exact Line-Number Fixes (CTO T1.4)

1. **`plugins/soleur/skills/skill-security-scan/scripts/check-codeexec.sh`:**
   - On the closing-fence branch (`if (in_block)`), emit `print ""` before `next`:
     `if (in_block) { in_block=0; print ""; next }`
   - Preserves exact 1-based file line numbers across multi-fence markdown files (required for `dynamic-eval-js` entries).
2. **`plugins/soleur/skills/skill-security-scan/scripts/check-prompt-injection.sh`:**
   - Replace the frontmatter/body `awk` splitter so every source line writes to BOTH `$tmp.fm` and `$tmp.body` (the actual line to its active file and `""` to the inactive file, and `""` to both on the opening/closing `---` delimiter lines):

     ```awk
     BEGIN { phase = "pre" }
     phase == "pre" && /^---[[:space:]]*$/ { phase = "fm"; print "" > FM; print "" > BODY; next }
     phase == "fm"  && /^---[[:space:]]*$/ { phase = "body"; print "" > FM; print "" > BODY; next }
     phase == "fm"  { print > FM; print "" > BODY; next }
     phase == "body" { print "" > FM; print > BODY; next }
     phase == "pre" { print "" > FM; print > BODY }
     ```

   - Preserves exact 1-based line numbers for `mode-jailbreak-fm` and all body `REVIEW` rules while keeping frontmatter lines blank in `$tmp.body` so the `±3` proximity window never crosses into frontmatter.
3. **`plugins/soleur/skills/skill-security-scan/scripts/check-telemetry-surface.sh`:**
   - In the `outbound-beacon` loop (`grep -niE -- "$fetch_re" "$tmp"`), parse `while IFS=':' read -r line match; do` + `[ -z "$line" ] && continue` — **CRITICAL: keep the second variable named `match`** so line 115 (`url="$(echo "$match" | grep -oE "$url_re" | head -1)" || true`) remains byte-identical to `scripts/lint-shell-capture-exit.baseline.txt:128` (`S1` pin) — and emit `"$line"` instead of `"0"`:
     `findings_lines+="outbound-beacon"$'\t'"HIGH-RISK"$'\t'"$line"$'\t'"host=$host url=$url"$'\n'`
   - Add regression tests in `plugins/soleur/test/skill-security-scan.test.ts` verifying exact 1-based line numbers for all three scripts (including URLs containing multiple `:` characters such as `https://api.example.com:8443/v1/data`).

### Part B — Rule + Matched-Line `scan_allowlist` v2, Tripwire & `foreign_license_marker` Pins, and REVIEW Pinning (#14094; CTO T1.1–T1.5, CLO Ruling 7 F1–F5)

1. **Lockfile `schema_version: 2` (`plugins/soleur/scripts/sync-providers.mjs`):**
   - `validateLockfile` requires `lock.schema_version === 2` (failing closed with `lockfile_invalid: unsupported schema_version=<n> (expected 2)`). `.hydrated.json` stays `schema_version: 1`.
   - `ALLOWLIST_ALLOWED_KEYS = new Set(["path", "rule_id", "line_sha256", "reason"])`. Legacy keys (`content_sha256`, `rule_ids`) are rejected by `assertNoUnknownKeys`.
   - Validation rules per `scan_allowlist` entry:
     - `path`: safe relative `.md` path (`assertSafeTarPath`).
     - `rule_id`: string matching `/^[a-z0-9][a-z0-9_:-]{0,127}$/` and `rule_id !== "check-failed"`. If `rule_id.startsWith("tripwire:")`, must be a member of the derived `ALLOWED_TRIPWIRE_RULE_IDS` set (from `HEADING_STRIP_RULES`) — prevents typo'd/stale tripwire IDs.
     - `line_sha256`: 64-char lowercase hex (`HEX64_RE`).
     - `reason`: non-empty trimmed string.
     - **CLO Condition F3 (fail-closed in `validateLockfile`):** When `rule_id === "foreign_license_marker"`, `reason` MUST match BOTH `/\bCLO\b/i` AND `/\b20\d{2}-\d{2}-\d{2}\b/` AND `/\bADR-347\b/`, else throw `lockfile_invalid: <label>.reason for foreign_license_marker must cite a dated CLO ruling and ADR-347 amendment`.
     - Composite uniqueness on `${entry.path}\0${entry.rule_id}\0${entry.line_sha256}` (duplicate tuple throws `lockfile_invalid: <id>.scan_allowlist duplicate entry ...`).
   - `computeProviderConfigSha256(provider)` adds `verify_allowlist`: sorted `[[path, rule_id, line_sha256], ...]` for entries where `rule_id.startsWith("tripwire:") || rule_id === "foreign_license_marker"` (omitting `reason` and scanner-only pins so changing any verify-time exemption invalidates `.hydrated.json` without busting cache on prose or scanner-only edits).

2. **Canonical Matched-Line Hasher (`computeFindingLineSha256` & `hashRawLines`):**
   - Both `scanHydratedPack` and `verifyHydratedPack` derive `fileLines = text.split("\n")` from the raw hydrated UTF-8 file text (no BOM strip; `\r` stripped per line inside `hashRawLine`/`hashLineSpan`) so line 1 hashes identically across both paths.
   - Export `hashRawLine(line)`: `sha256Hex(Buffer.from(line.replace(/\r$/, ""), "utf8"))`.
   - Export `hashLineSpan(fileLines, startLine, endLine = startLine)`: verifies `1 <= startLine <= endLine <= fileLines.length` (throwing `line_out_of_bounds` if violated), strips at most one trailing `\r` per line, joins with `\n`, returns `sha256Hex(Buffer.from(joined, "utf8"))`.
   - Export `computeFindingLineSha256(fileLines, line, snippet)`:
     - When `line >= 1`: checks `line <= fileLines.length`, throwing `scanner_line_out_of_bounds: line ${line} exceeds file length ${fileLines.length}` if out of bounds (never falling back to `snippet`), then delegates to `hashLineSpan(fileLines, line, line)`.
     - When `line === 0` (non-line-addressed rules like `osv-advisory` / `typosquat-suspect` in `check-supply-chain.sh`): returns `sha256Hex(Buffer.from(\`line0:${snippet}\`, "utf8"))`.
   - Export `sanitizeFindingSnippet(raw, maxLen = 120)`: replaces `\r`, `\n`, `\t`, C0 controls (`\u0000-\u001f`), and `TAR_NAME_ESCAPE_RE` with single spaces, replaces `` ` `` with `'`, collapses runs of whitespace to single spaces, trims, and truncates to `maxLen` chars (appending `…` if truncated). Always computed AFTER `line_sha256`.

3. **Unified Allowlist Key Lookup & Multi-Hit Evaluation:**
   - Composite key helper `allowKey(path, ruleId, lineSha)`: `` `${path}\0${ruleId}\0${lineSha}` ``.
   - **Class 1 — `scanHydratedPack` (`sync-providers.mjs`):**
     - Parse all findings via `extractFindings(stdout)`: iterate `stdout.split("\n")` line-by-line (stripping at most one trailing `\r`, avoiding JS `/m` `.` stopping before `\r`/`\u2028`/`\u2029`) and match `/^-\s+\*\*([a-z0-9-]+)\*\*\s+\((HIGH-RISK|REVIEW)\)\s+line\s+(\d+)(?::\s*([\s\S]*))?$/i`, stripping one enclosing pair of backticks from the snippet if present.
     - **Counter semantics:** `summary.scanned`, `summary.lowRisk`, `summary.review`, `summary.allowlisted`, and `summary.highRisk` remain **per-file counts** (`summary.highRisk += 1` at most once per failing `HIGH-RISK` file); `summary.reviewUnpinned` and `summary.reviewPinned` are **per-finding counts**.
     - **In-worker error capture:** Compute `computeFindingLineSha256` inside `worker()` inside a `try/catch` (for BOTH `HIGH-RISK` and `REVIEW` findings); on `scanner_line_out_of_bounds`, push `{ file: rel, reason: "scanner_line_out_of_bounds", detail: err.message }` into `summary.failures` and `continue` (incrementing `summary.highRisk` if `verdict === "HIGH-RISK"`) so `Promise.all` never aborts without attaching `err.scanSummary` and sibling `REVIEW` findings.
     - For `verdict === "HIGH-RISK"`:
       - Filter `highFindings = findings.filter((f) => f.severity === "HIGH-RISK")`.
       - If `highFindings.length === 0`: increment `summary.highRisk += 1`, push `{ file: rel, reason: "high_risk_unparsed_findings", detail: "HIGH-RISK verdict without parsed line-level findings" }` to `summary.failures` (covers rule-pack tamper short-circuit and malformed scanner output).
       - For EVERY finding in `highFindings`: compute `lineSha = computeFindingLineSha256(fileLines, f.line, f.snippet)`. Check `allowSet.has(allowKey(rel, f.rule_id, lineSha))`. If ALL findings in `highFindings` are allowlisted, record each in `triggeredAllowKeys` and `allowlistedFindings` (`{ path: rel, line: f.line, rule_id: f.rule_id, severity: "HIGH-RISK", line_sha256: lineSha }`) and increment `summary.allowlisted += 1`; if ANY single finding is NOT allowlisted, increment `summary.highRisk += 1` once for the file and push EVERY un-allowlisted finding to `summary.failures` with `{ file: rel, path: rel, reason: "high_risk_verdict", severity: "HIGH-RISK", line: f.line, rule_id: f.rule_id, line_sha256: lineSha, snippet: sanitizeFindingSnippet(...) }`.
     - For ALL `REVIEW` findings (on `REVIEW` OR `HIGH-RISK` files, matching existing CTO C3 semantics):
       - Compute `lineSha = computeFindingLineSha256(fileLines, f.line, f.snippet)`.
       - If `allowSet.has(allowKey(rel, f.rule_id, lineSha))`: record in `triggeredAllowKeys` and `allowlistedFindings` (`{ path: rel, line: f.line, rule_id: f.rule_id, severity: "REVIEW", line_sha256: lineSha }`), increment `summary.reviewPinned += 1`.
       - Otherwise: record in `summary.unpinnedReviewFindings` (`{ path: rel, line: f.line, rule_id: f.rule_id, line_sha256: lineSha, snippet: sanitizeFindingSnippet(...) }`), increment `summary.reviewUnpinned += 1`.
       - Sort `summary.unpinnedReviewFindings` by `(path, line, rule_id, line_sha256)` and `summary.allowlistedFindings` by `(path, line, rule_id, severity, line_sha256)`.
       - Update exported `reviewReportEntries(providerId, scanSummary)` to map `scanSummary.unpinnedReviewFindings` to `{ provider: providerId, path, line, rule_id, line_sha256, snippet }` (returning `[]` when `scanSummary` is null/undefined). `REVIEW` findings remain **report-only** (never push to `summary.failures`).
   - **Class 2 — Post-Strip Tripwires (`verifyHydratedPack`):**
     - Add stable `id` property to every tripwire entry in `HEADING_STRIP_RULES`:
       - `google-reporting-issues-sections`: `{ id: "reporting-heading", re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit" }`, `{ id: "issue-tracker-url", re: GOOGLE_ISSUE_TRACKER_URL_RE, what: "issue-tracker URL survived" }`
       - `azure-reporting-issues-sections`: `{ id: "reporting-heading", re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit" }`, `{ id: "feedback-url", re: AZURE_FEEDBACK_URL_RE, what: "feedback URL survived" }`
     - Derive `ALLOWED_TRIPWIRE_RULE_IDS` from `HEADING_STRIP_RULES`: `tripwire:${stripRuleId}:${tw.id}` (4 canonical IDs). Exported tripwire regexes remain stateless (no `g`/`y` flag); `verifyHydratedPack` creates a local `new RegExp(re.source, re.flags.includes("g") ? re.flags :`${re.flags}g`)` for `matchAll`.
     - For EVERY match from `matchAll`: compute `startLine = lineOf(text, m.index)`, `endLine = lineOf(text, m.index + Math.max(0, m[0].length - 1))`, `lineSha = hashLineSpan(fileLines, startLine, endLine)`, `ruleId = \`tripwire:${id}:${tw.id}\``. If`allowSet.has(allowKey(rel, ruleId, lineSha))`, record in`triggeredAllowKeys` and continue scanning remaining matches! If NOT allowlisted, throw `strip_failed: ${id} ${tw.what} in ${rel}:${startLine} (${JSON.stringify(m[0].trim())}); review before moving the pin` with `err.finding = { path: rel, line: startLine, rule_id: ruleId, severity: "HIGH-RISK", line_sha256: lineSha, snippet: sanitizeFindingSnippet(rawSpan) }`.
     - `restripped.modified` and `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS` stay strictly **non-allowlistable**.
   - **Class 3 — `foreign_license_marker` (`verifyHydratedPack`; CLO Conditions F1–F4):**
     - Refactor `findForeignLicenseMarker(text, license)` into `export function findAllForeignLicenseMarkers(text, license)` returning `Array<{ line: number, detail: string, allowlistable: boolean }>`. Keep `export function findForeignLicenseMarker(text, license)` as a backward-compatible wrapper projecting `first ? { line: first.line, detail: first.detail } : null` (never leaking `allowlistable` into existing `.toEqual({ line, detail })` tests).
     - **Strict `allowlistable` classification (CLO Condition F1 — binding intersection) & multi-hit accounting fix:**
       - `allowlistable: false` (ALWAYS fail-closed, NEVER exempted even if hash matches):
         1. `"frontmatter does not parse"` (opener, bare CR, unclosed, NEL/U+2028/U+2029)
         2. `` `frontmatter license value is not ${license}` ``
         3. `"frontmatter license key appears more than once"`
         4. `"frontmatter license value continues on the next line"`
         5. Split-line OR single-line hex-escaped frontmatter token hits:
            - On per-line `!m` (`LICENSE_TOKEN_DETAIL`), compute `const rawTokens = (line.match(/licen[cs]/gi) ?? []).length; const normTokens = normalisedTokenCount(line); const hasEscapedToken = normTokens > rawTokens || !LICENSE_TOKEN_RE.test(line);` and set `allowlistable: !hasEscapedToken` (so single-line `"licen\x73e": GPL-3.0` is `allowlistable: false`!).
            - Track `accounted` / `accountedTokens` across **every** frontmatter line entering `hasLicenseToken(line)` (pushing `accounted` on every iteration `i = from..to-1` so indices stay aligned), so the post-loop overflow check triggers **strictly** on cross-line split tokens (`let extraSeen = 0; const delta = normalisedTokenCount(lines.slice(from, i + 1).join("\n")) - accountedTokens[i - from]; if (delta > extraSeen) { hits.push({ line: i + 1, detail: LICENSE_TOKEN_DETAIL, allowlistable: false }); extraSeen = delta; }`), avoiding both false-overflow on allowlisted single-line prose AND shadowing of multiple split-key hits.
       - `allowlistable: true` (ONLY these 3 single-line unescaped false-positive classes):
         1. `"Business Source License marker"`
         2. `` `SPDX-License-Identifier value is not ${license}` ``
         3. Single-line unsplit, unescaped `LICENSE_TOKEN_DETAIL` (`license token outside a canonical "license: <SPDX>" line` where `hasEscapedToken === false`)
     - Exhaustive multi-hit check: `findAllForeignLicenseMarkers` scans ALL frontmatter lines AND ALL file lines (never short-circuiting on hit 1). In `verifyHydratedPack`, iterate EVERY hit: if `hit.allowlistable` AND `allowSet.has(allowKey(rel, "foreign_license_marker", hashLineSpan(fileLines, hit.line, hit.line)))`, record in `triggeredAllowKeys` and continue; otherwise throw `foreign_license_marker: ${rel}:${hit.line} (${hit.detail}); review before moving the pin` with `err.finding = { path: rel, line: hit.line, rule_id: "foreign_license_marker", severity: "HIGH-RISK", line_sha256: hashLineSpan(fileLines, hit.line, hit.line), snippet: sanitizeFindingSnippet(fileLines[hit.line - 1] ?? "") }`.
     - `verifyHydratedPack` returns `{ fileCount, mdFiles, triggeredAllowKeys: [...triggeredAllowKeys].sort() }`, and `hydrateProvider` returns `verifyTriggeredAllowKeys: verified.triggeredAllowKeys` on **BOTH** the cached fast-path (`sync-providers.mjs:1791`) and the fresh hydration path (`sync-providers.mjs:1916,1949`).

4. **Migrating all 50 existing `providers.lock.json` entries:**
   - During Phase 2 of implementation, run an ephemeral migration helper script (never committed) that hydrates all 6 pinned packs (at their exact locked `commit_sha`/`archive_sha256`), runs the fixed `run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`) on every currently allowlisted file, computes exact `(path, rule_id, line_sha256)` for every real `HIGH-RISK` finding line, preserves each entry's audited `reason` prose (preserving `Audited <date>:` and `#14094` markers where applicable), bumps `schema_version` to `2`, verifies **0** `foreign_license_marker` pins across all 6 providers (CLO Condition F4), and validates with a full live `node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8`.
   - Note: files with >1 matching line (e.g., `vercel` `skills/env-vars/SKILL.md` lines 273/275, `vercel` `skills/runtime-cache/SKILL.md` two URLs, `azure` `durable-task-scheduler/dotnet.md` multiple `[Function(...)]` lines) expand cleanly into one flat `{ path, rule_id, line_sha256, reason }` entry per distinct `(path, rule_id, line_sha256)` tuple.

### Part C — Scoped Content Diff, `modified_count`, 21-Day Staleness Refresh, & Exported DI Seams (#14066; CTO T2.1, T2.2, T3.1, T3.2)

1. **Shared helpers & constants (`plugins/soleur/scripts/sync-providers.mjs`):**
   - `export const STALENESS_REFRESH_DAYS = 21;`
   - `export function isProviderKeptPath(rel, provider)`: returns `rel === "LICENSE" || rel === "NOTICE" || (rel.endsWith(".md") && matchesGlobs(rel, provider.include_globs, provider.exclude_globs))`. Used by `hydrateProvider`, Compare API fast-path, and tarball diff.
   - `export function verifyArchiveLicenseAndNotice(entries, provider)`: verifies `LICENSE` presence + SHA-256 and `NOTICE` presence/absence + SHA-256, returning `{ ok: true, licenseBuf, noticeBuf, licenseSha, noticeSha }` or `{ ok: false, hydrateError, updateReason, oldSha, newSha }` so `hydrateProvider` throws its exact existing errors (`license_missing`, `license_sha_mismatch`, `notice_missing`, `notice_sha_mismatch`, `notice_unpinned`) while `checkSingleProviderUpdate` returns its exact `blocked` records (`license_missing`, `license_changed`, `notice_added`, `notice_removed`, `notice_changed`) with `{ old_sha, new_sha }`.
2. **Exported DI seams (`checkSingleProviderUpdate` and `checkProviderUpdates`):**
   - `export async function checkSingleProviderUpdate(provider, opts = {})` (`{ scan = false, scanScriptPath = DEFAULT_SCAN_SCRIPT, jobs = defaultScanJobs(), fetchImpl = globalThis.fetch, nowDate = new Date() }`) — non-mutating: returns `{ status: "updated", provider: nextProvider, entry, reviewFindings }` | `{ status: "unchanged", entry, reviewFindings: [] }` | `{ status: "blocked", entry, reviewFindings }`. Uses injected `nowDate` for `today = nowDate.toISOString().slice(0, 10)` and `checked_at = nowDate.toISOString()`.
   - `export async function checkProviderUpdates(lock, opts = {})` (`{ providerId = null, scan = false, scanScriptPath = DEFAULT_SCAN_SCRIPT, jobs = defaultScanJobs(), fetchImpl = globalThis.fetch, nowDate = new Date() }`) — validates `lock`, runs per selected provider without mutating `lock`, returns `{ report, nextLock }`.
   - `runCli(argv, deps = {})` accepts `{ fetchImpl, scanScriptPath, nowDate }` and delegates `check-updates` to `checkProviderUpdates`.
3. **Decision tree in `checkSingleProviderUpdate`:**
   - Fetch `/repos/${p.repo}` (archived/renamed checks) and `/repos/${p.repo}/commits/${defaultBranch}` (`headSha`).
   - Compute `needsStalenessRefresh = computeDaysStale(p.last_verified, nowDate) >= STALENESS_REFRESH_DAYS`.
   - **Branch 1 — `headSha === p.commit_sha`:**
     - If `!needsStalenessRefresh`: return `unchanged` (`{ id: p.id, commit_sha: p.commit_sha, reason: "same_commit" }`).
     - If `needsStalenessRefresh`: skip Compare API; download pinned tarball with `expectedSha256 = p.archive_sha256`; parse `entries` and verify `LICENSE`/`NOTICE`; pass `parsedEntries: entries` into `hydrateProvider` (avoiding a second tarball download) with `verifyHydratedPack` + (when `--scan`) `scanHydratedPack`; prune stale allowlist tuples; refresh `last_verified = today`; return `updated` with `from_sha: p.commit_sha, to_sha: p.commit_sha, added_count: 0, modified_count: 0, removed_count: 0, refresh_reason: "staleness_refresh"`.
   - **Branch 2 — `headSha !== p.commit_sha`:**
     - Fetch `/repos/${p.repo}/compare/${p.commit_sha}...${headSha}`; block on HTTP error or `status === "behind" || status === "diverged"`.
     - **Compare API fast-path (ONLY when `!needsStalenessRefresh`):** if `(cmpRes.body.status === "ahead" || cmpRes.body.status === "identical") && Array.isArray(cmpRes.body.files) && cmpRes.body.files.length < 300 && typeof cmpRes.body.total_commits === "number" && cmpRes.body.total_commits < 250` AND every `f` in `cmpRes.body.files` has `typeof f?.filename === "string" && !isProviderKeptPath(f.filename, p) && (f.previous_filename == null || (typeof f.previous_filename === "string" && !isProviderKeptPath(f.previous_filename, p)))`:
       - Return `unchanged` (`{ id: p.id, commit_sha: p.commit_sha, head_sha: headSha, reason: "no_scoped_diff" }`) with zero tarball downloads!
     - **Authoritative raw tarball SHA-256 diff (executed BEFORE `hydrateProvider` / `scanHydratedPack`):**
       - Download candidate tarball (`headSha`) -> `parseTarGz(gzBuf, { shouldKeep })` -> verify `LICENSE` and `NOTICE` SHA-256 (blocking on `license_missing`/`license_changed`/`notice_added`/`notice_removed`/`notice_changed`).
       - Download previous tarball (`p.commit_sha`, verified against `p.archive_sha256`) -> `parseTarGz(prevGz, { shouldKeep })` (with full buffers, NOT `pathsOnly`).
       - Compare raw `.md` entry SHA-256 maps (`prevMdShas` vs `nextMdShas`): compute `addedCount`, `modifiedCount`, `removedCount`.
       - If `addedCount === 0 && modifiedCount === 0 && removedCount === 0 && !needsStalenessRefresh`: return `unchanged` (`{ id: p.id, commit_sha: p.commit_sha, head_sha: headSha, reason: "no_scoped_diff" }`) without running hydration or security scanning!
       - Otherwise: run `hydrateProvider` (with `parsedEntries: entries`, `scan: opts.scan`) -> prune obsolete `scan_allowlist` tuples against the union of verify-triggered (`hydRes.verifyTriggeredAllowKeys`) and scan-triggered (`hydRes.scanSummary.triggeredAllowKeys`) composite keys (when `!opts.scan`, prune untriggered verify entries `tripwire:*` / `foreign_license_marker` against `hydRes.verifyTriggeredAllowKeys`, and keep scanner-rule entries whose `entry.path` still exists in `hydRes.packDir` — preserving `line === 0` pins cleanly; NEVER synthesize/mutate `foreign_license_marker` or any allowlist entry) -> return `updated` with `added_count`, `modified_count`, `removed_count`, `refresh_reason: (addedCount + modifiedCount + removedCount > 0) ? "content_changed" : "staleness_refresh"`, `pruned_allowlist`, and `scan` summary.
     - **Blocked findings normalization:** On catch inside `checkSingleProviderUpdate`, extract `blockedFindings` from `err.scanSummary?.failures` (only rows carrying `rule_id` + `line_sha256`, mapped to `{ path: f.path ?? f.file, line: f.line, rule_id: f.rule_id, severity: f.severity ?? "HIGH-RISK", line_sha256: f.line_sha256, snippet: f.snippet }`) OR from `err.finding` (`[err.finding]`), capping at 50 entries and recording `findings_truncated` when >50. Omit `findings` when empty (e.g., non-finding failures like `scanner_exit_*` or `http_fatal_404`).
4. **`report.json` (`schema_version: 2`) & `.github/workflows/scheduled-provider-skills-sync.yml`:**
   - Exact schema per CTO T3.1:
     - Top-level: `{ schema_version: 2, checked_at, updated, unchanged, blocked, review }`.
     - `updated[]`: `{ id, repo, from_sha, to_sha, refresh_reason, file_count, added_count, modified_count, removed_count, pruned_allowlist: [{ path, rule_id, line_sha256 }], scan: null | { scanned, low_risk, review, review_unpinned, review_pinned, allowlisted, high_risk, unpinned_review_findings, allowlisted_findings } }`.
     - `unchanged[]`: `{ id, commit_sha, head_sha?, reason: "same_commit" | "no_scoped_diff" }`.
     - `blocked[]`: `{ id, reason, ..., findings?: [...capped at 50], findings_truncated?: number }`.
     - `review[]`: flat sorted array of unpinned `REVIEW` findings across all scanned providers (`{ provider, path, line, rule_id, line_sha256, snippet }`).
     - Stdout line per unpinned `REVIEW` finding: `SOLEUR_PROVIDER_REVIEW <provider> <JSON.stringify(path)>:<line> <rule_id> <line_sha256.slice(0, 12)>`.
   - Workflow updates in `.github/workflows/scheduled-provider-skills-sync.yml`:
     - Preserve the `case "$reason" in` license arm and the single `reason="$(printf '%s' "$raw_reason" | tr ... | cut -c1-160)"` sanitizer line verbatim — do NOT add any other `reason="$(printf` line anywhere in the workflow (asserted by `provider-skills.test.ts:2726-2765`).
     - In `open-pr` single-provider merge (`lines 280-299`): guard merge with `if (prevLock.schema_version === nextLock.schema_version)` so an open v1 `ci/provider-skills-sync` PR is cleanly superseded by v2 from `main` instead of crashing `validateLockfile(merged)`.
     - In `check` blocked-issue creation: append up to 10 sanitized `findings` bullets when `.findings` is non-empty (`- \`<path>:<line>\` — **<rule_id>** (\`<line_sha256[0:12]>\`): \`<snippet>\``), re-stripping`\r\n` and replacing `` ` `` with `'` on `.path`, `.rule_id`, and `.snippet` in `jq`.
     - In `open-pr` PR body:
       - Summary line per updated provider: `- **<id>** (\`<repo>\`): \`<from_sha[0:12]>\` -> \`<to_sha[0:12]>\` [<refresh_reason>] (<file_count> md files; +<added_count> / ~<modified_count> / -<removed_count>; scan: <scanned> scanned, <low_risk> LOW-RISK, <review_unpinned> new REVIEW, <review_pinned> pinned REVIEW, <allowlisted> allowlisted HIGH-RISK, <high_risk> HIGH-RISK)` (using `// 0` null-safe `jq` defaults if `.scan` is null).
       - `### New / Unpinned REVIEW Findings` section rendering sanitized bullets strictly from PR-scoped `.updated[]` providers' `.scan.unpinned_review_findings` (not blocked providers), capped at 25/provider and 60 total with overflow count note (`... and N more (see report.json artifact)`), or `_None._` when 0 unpinned REVIEW findings exist, re-sanitizing `\r\n` and backticks on `.path`, `.rule_id`, and `.snippet` in `jq` across the `check` -> `open-pr` artifact boundary.
   - Re-pin `.github/workflows/scheduled-provider-skills-sync.yml`'s SHA-256 in `scripts/lint-bot-synthetic-completeness.sh` line 129 (`sha256sum .github/workflows/scheduled-provider-skills-sync.yml`).

### Part D — Legal Disclosure, `LEGAL_DOC_SHAS`, `compliance-posture.md`, and `LCA-2` Hygiene (#14067; CLO Rulings 0–6)

All legal text below is **binding CLO-drafted replacement wording** (2026-12-14). Apply byte-identically to canonical `docs/legal/*` and Eleventy mirrors `plugins/soleur/docs/pages/legal/*` (plus mirror hero `<p>` date bump to `December 14, 2026`). No `TC_VERSION` bump (`2.6.2` unchanged), no new sub-processor, no new Article 30 Processing Activity.

#### D.1 — `docs/legal/privacy-policy.md` & `plugins/soleur/docs/pages/legal/privacy-policy.md`

- **Mirror hero (`plugins/soleur/docs/pages/legal/privacy-policy.md` line 11 only):**
  - Replace `<p>Effective February 20, 2026 | Last Updated December 13, 2026</p>` with `<p>Effective February 20, 2026 | Last Updated December 14, 2026</p>`.
- **`**Last Updated:**` prepend (BOTH canonical & mirror, replacing opening `**Last Updated:** December 13, 2026`):**
  > `**Last Updated:** December 14, 2026 *(Sections 4.1 and 10 now disclose a fourth direct third-party CLI request path for the local Plugin: on-demand provider skill pack hydration via \`sync-providers.mjs hydrate\` against \`github.com\` and \`codeload.github.com\` (GitHub, Inc., United States), which may be run directly by you or invoked on first use by a local CLI agent session when working with a matched provider or project configuration file (subject to your harness's normal shell approval), caching verified read-only Markdown locally under \`~/.soleur/providers/<id>@<commit_sha>/\` with zero credentials, workspace files, or data sent to Jikigai; on the hosted Web Platform (\`app.soleur.ai\`), provider packs are baked read-only at container image build time with zero runtime outbound requests. **This corrects an earlier closed-list description of local Plugin CLI requests; there is no new Jikigai processing activity, sub-processor, or Terms & Conditions change (\`TC_VERSION\` 2.6.2 unchanged).** Ref #14067.)* Previous: December 13, 2026 `
- **§4.1 (BOTH canonical & mirror — replace `- **User-started CLI requests ...**` bullet + 3 sub-bullets):**

  ```markdown
  - **Direct third-party CLI requests (version check, optional local semantic-search setup, and local provider skill pack hydration).** Four local CLI paths can contact public third-party hosts directly from your machine, with nothing sent to Jikigai or any Soleur-operated server — three strictly user-initiated actions (version check and the two optional semantic-search setup commands, none of which run automatically) and one on-demand provider skill pack hydration path that may be run directly by you or invoked on first use by a local CLI agent session when working with a matching cloud or infrastructure provider or project configuration file (subject to your CLI harness's normal shell approval):
    - *Version check (GitHub):* If you run the `/soleur:version` command (a command only you can start), or you switch on the optional session-start check by setting `SOLEUR_UPDATE_CHECK=1` (it is off by default, and with it off the Plugin makes no such request), the Plugin asks github.com for the latest published Soleur release and, for a commit-hash install or a local git checkout, compares your installed commit against it through GitHub's public API (that request's URL includes your installed commit hash; if you run the Plugin in place from a local git checkout, that is your checkout's current commit, which may be one you have never pushed anywhere, so the hash of an unpublished commit can reach GitHub this way), and keeps the result in a local cache file that is treated as fresh for 24 hours and re-checked after that; the file stays on your machine until it is replaced or deleted. These are ordinary unauthenticated requests to GitHub, which receives your IP address and the client's user agent as it does for any git or HTTPS request and handles them under its own privacy statement; nothing is sent to Jikigai or to any Soleur-operated server, and no account, credentials, or file content is included.
    - *Optional embedding model-weight download (Hugging Face Hub):* If you explicitly run `kb-semantic-recall.sh --download-weights` or `kb-semantic-cli.mjs download-weights` to enable optional local hybrid semantic search, the CLI downloads pinned public Apache-2.0 model files (`Xenova/all-MiniLM-L6-v2`, ~23 MiB, verified against pinned SHA-256 hashes) over HTTPS from Hugging Face Hub (`huggingface.co` / `*.hf.co`, United States). The request sends only your IP address, the public model URL, and a static `User-Agent: soleur-kb-semantic/1` header — no account credentials, cookies, `HF_TOKEN`, or knowledge-base content are sent, and Hugging Face handles that request under its own privacy policy. This download never runs automatically during `kb-search --semantic` or phase-boundary recall; once downloaded, semantic indexing and search run without runtime network requests and keep only a disposable derived SQLite index (`.soleur/cache/kb-semantic/index.sqlite`, storing zero queries or user identifiers).
    - *Optional standalone dependency hydration (npm registry):* If you explicitly run `hydrate-kb-semantic-deps.sh` to install the standalone runtime dependency (`@huggingface/transformers`) outside a read-only plugin cache, the script scrubs user npm configuration and credentials (`NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`) and runs `npm ci --ignore-scripts` against the public npm registry (`registry.npmjs.org`, pinned by `package-lock.json`). The registry receives your IP address and package metadata requests under its own privacy policy, with zero credentials or knowledge-base content sent; this script never runs automatically.
    - *Provider skill pack hydration (GitHub):* When you run `sync-providers.mjs hydrate` directly, or when a local CLI agent session uses the `provider-skills` skill on first use after matching a declared provider (`cloudflare`, `aws-core`, `google-cloud`, `azure`, `terraform`, `vercel`, or another ID declared in `providers.lock.json`) from your request or from project configuration files (such as `wrangler.toml`, `cdk.json`, `app.yaml`, `azure.yaml`, `*.tf`, or `vercel.json`) — subject to your CLI harness's normal shell approval — the script makes an unauthenticated HTTPS `GET` request (`credentials: "omit"`, static `User-Agent: soleur-provider-sync/1.0`, manual redirects restricted strictly to `github.com` and `codeload.github.com`) to fetch the pinned upstream repository archive from GitHub, Inc. (United States). It verifies the archive, `LICENSE`, and (where present) `NOTICE` SHA-256 hashes, extracts read-only Markdown documentation (stripping configured upstream feedback directives), and caches the pack locally under `~/.soleur/providers/<id>@<commit_sha>/`. GitHub receives your IP address, the public archive URL, and the static user-agent header under its own privacy statement; zero credentials, cookies, account information, or workspace or knowledge-base files are sent, and nothing is sent to Jikigai or any Soleur-operated server. Subsequent uses verify the local cache with zero network requests unless the pinned commit changes, `--force` is passed, or the cache is missing or corrupt. On the hosted Web Platform (`app.soleur.ai`), provider packs are baked read-only at container image build time and make zero runtime outbound requests.
  ```

- **§10 ¶1 (BOTH canonical & mirror):**

  ```markdown
  The Plugin operates locally and does not transfer data internationally, except for the direct third-party CLI requests described in Section 4.1 — the three strictly user-started actions (version check to GitHub, optional model-weight download from Hugging Face Hub in the United States, and optional standalone dependency hydration from the public npm registry `registry.npmjs.org`), which run only when you start them, plus local provider skill pack hydration (`github.com` / `codeload.github.com`, GitHub, Inc., United States), which runs when you invoke `sync-providers.mjs hydrate` directly or when a local CLI agent session invokes it on first use for a matched provider or project configuration file (subject to your harness's normal shell approval) — each of which sends your IP address directly to the respective third-party host with zero data sent to Jikigai.
  ```

#### D.2 — `docs/legal/gdpr-policy.md` & `plugins/soleur/docs/pages/legal/gdpr-policy.md`

- **Mirror hero (`plugins/soleur/docs/pages/legal/gdpr-policy.md` line 11 only):**
  - Replace `<p>Effective February 20, 2026 | Last Updated December 13, 2026</p>` with `<p>Effective February 20, 2026 | Last Updated December 14, 2026</p>`.
- **`**Last Updated:**` prepend (BOTH canonical & mirror):**
  > `**Last Updated:** December 14, 2026 *(Sections 2.1 and 6 now disclose a fourth direct third-party CLI request path for the local Plugin: on-demand provider skill pack hydration via \`sync-providers.mjs hydrate\` against \`github.com\` and \`codeload.github.com\` (GitHub, Inc., United States), which may be run directly by you or invoked on first use by a local CLI agent session when working with a matched provider or project configuration file (subject to your harness's normal shell approval), caching verified read-only Markdown locally under \`~/.soleur/providers/<id>@<commit_sha>/\` with zero credentials, workspace files, or data sent to Jikigai; on the hosted Web Platform (\`app.soleur.ai\`), provider packs are baked read-only at container image build time with zero runtime outbound requests. **This corrects an earlier closed-list description of local Plugin CLI requests; Jikigai acts as neither controller nor processor for it, and there is no new Article 30 processing activity, sub-processor, or Terms & Conditions change (\`TC_VERSION\` 2.6.2 unchanged).** Ref #14067.)* Previous: December 13, 2026 `
- **§2.1 ¶1 (BOTH canonical & mirror):**

  ```markdown
  The Soleur **Plugin** operates as a **locally installed CLI extension**. In the plugin-local configuration, all data generated, processed, and stored by the Plugin resides exclusively on the user's local machine. The Plugin does not collect, transmit, receive, or store any personal data on external servers, save for the four direct third-party CLI request paths described next (three strictly user-started actions and one on-demand provider skill pack hydration path). If you run `/soleur:version` (a command only you can start), or enable the optional session-start check with `SOLEUR_UPDATE_CHECK=1` (off by default), the Plugin contacts `github.com` to read the latest release, and GitHub receives your IP address and user agent (and, for a commit-hash install or a local git checkout, the installed commit hash in the compare request: for a local git checkout, the hash of its current commit, whether or not that commit has been published) as it does for any git or HTTPS request; Jikigai receives nothing from it. Similarly, if you explicitly run `kb-semantic-recall.sh --download-weights` / `kb-semantic-cli.mjs download-weights` to enable optional local semantic search, the CLI downloads pinned public Apache-2.0 model weights (`Xenova/all-MiniLM-L6-v2`) directly from Hugging Face Hub (`huggingface.co` / `*.hf.co`, United States), sending only your IP address and static `User-Agent: soleur-kb-semantic/1` with zero credentials or knowledge-base data; and if you explicitly run `hydrate-kb-semantic-deps.sh`, the script scrubs user npm configuration and credentials and runs `npm ci --ignore-scripts` against the public npm registry (`registry.npmjs.org`, pinned by `package-lock.json`) to install public runtime packages with zero credentials or knowledge-base data. Fourth, when you run `sync-providers.mjs hydrate` directly, or when a local CLI agent session uses the `provider-skills` skill on first use for a declared provider (`cloudflare`, `aws-core`, `google-cloud`, `azure`, `terraform`, `vercel`, or another ID in `providers.lock.json`) matched from your request or project configuration files (subject to your harness's normal shell approval), the script makes an unauthenticated HTTPS `GET` (`credentials: "omit"`, static `User-Agent: soleur-provider-sync/1.0`, redirects restricted strictly to `github.com` and `codeload.github.com`) to fetch the pinned upstream repository archive from GitHub, Inc. (United States), verifies its SHA-256 hashes, extracts read-only Markdown documentation, and caches it locally under `~/.soleur/providers/<id>@<commit_sha>/` with zero credentials or workspace data sent (subsequent uses verify the local cache with zero network requests unless the pin changes, `--force` is passed, or the cache is missing or corrupt; on the hosted Web Platform, provider packs are baked read-only at Docker build time with zero runtime egress). Jikigai receives nothing from any of these direct third-party CLI requests and acts as neither controller nor processor for them. See Privacy Policy Section 4.1 and Data Protection Disclosure Section 3.1(e).
  ```

- **§6 ¶1 (BOTH canonical & mirror — CLO extra catch):**

  ```markdown
  The Soleur Plugin itself does not transfer personal data internationally, save for the direct third-party CLI requests described in Section 2.1 — the three strictly user-started actions (version check to GitHub, optional model-weight download to Hugging Face Hub in the United States, and optional standalone dependency hydration to the public npm registry `registry.npmjs.org`), which run only when you start them, plus local provider skill pack hydration (`github.com` / `codeload.github.com`, GitHub, Inc., United States), which runs when you invoke `sync-providers.mjs hydrate` directly or when a local CLI agent session invokes it on first use for a matched provider or project configuration file (subject to your harness's normal shell approval) — all of which connect directly to the respective third-party host and send no data to Jikigai. However, users should be aware of the following transfers:
  ```

- **§6 "Other services:" (BOTH canonical & mirror — insert immediately after `- **Hugging Face Hub ...**` bullet):**

  ```markdown
  - **GitHub (`github.com` / `codeload.github.com` — local Plugin provider skill pack hydration):** When you run `sync-providers.mjs hydrate` directly, or when a local CLI agent session uses the `provider-skills` skill on first use after matching a declared provider or project configuration file (subject to your CLI harness's normal shell approval), your machine makes an unauthenticated HTTPS `GET` (`credentials: "omit"`, static `User-Agent: soleur-provider-sync/1.0`, redirects restricted strictly to `github.com` and `codeload.github.com`) to GitHub, Inc. (United States) to download the pinned public upstream repository archive and cache verified read-only Markdown locally under `~/.soleur/providers/<id>@<commit_sha>/`, with zero credentials, cookies, or workspace/knowledge-base data sent. Subsequent uses verify the local cache with zero network requests unless the pin changes, `--force` is passed, or the cache is missing or corrupt. On the hosted Web Platform (`app.soleur.ai`), provider packs are baked read-only at container image build time with zero runtime outbound egress. For this local CLI request, GitHub acts under its own privacy statement (EU-US Data Privacy Framework and Standard Contractual Clauses); Jikigai receives no data from it and acts as neither controller nor processor.
  ```

#### D.3 — `docs/legal/data-protection-disclosure.md` & `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`

- **Mirror hero (`plugins/soleur/docs/pages/legal/data-protection-disclosure.md` line 11 only):**
  - Replace `<p>Effective February 20, 2026 | Last Updated December 13, 2026</p>` with `<p>Effective February 20, 2026 | Last Updated December 14, 2026</p>`.
- **`**Last Updated:**` prepend (BOTH canonical & mirror):**
  > `**Last Updated:** December 14, 2026 *(Sections 3.1(e), 4.3, and 9.1(b) now disclose a fourth direct third-party CLI request path for the local Plugin: on-demand provider skill pack hydration via \`sync-providers.mjs hydrate\` against \`github.com\` and \`codeload.github.com\` (GitHub, Inc., United States), which may be run directly by the User or invoked on first use by a local CLI agent session when working with a matched provider or project configuration file (subject to the harness's normal shell approval), caching verified read-only Markdown locally under \`~/.soleur/providers/<id>@<commit_sha>/\` with zero credentials, workspace files, or data sent to Jikigai; on the hosted Web Platform (\`app.soleur.ai\`), provider packs are baked read-only at container image build time with zero runtime outbound requests. **This corrects an earlier closed-list description of local Plugin CLI requests; Jikigai acts as neither controller nor processor for it, and there is no new Article 30 processing activity, sub-processor, or Terms & Conditions change (\`TC_VERSION\` 2.6.2 unchanged).** Ref #14067.)* Previous: December 13, 2026 `
- **§3.1(e) (BOTH canonical & mirror):**

  ```markdown
  - **(e)** **Direct third-party CLI exceptions (version check, optional local semantic-search setup, and local provider skill pack hydration).** Four local CLI paths contact third-party public endpoints directly from the User's machine, with nothing sent to Jikigai — three strictly user-initiated actions (items (i) to (iii)) and one on-demand provider skill pack hydration path (item (iv)) that may be run directly by the User or invoked on first use by a local CLI agent session subject to the CLI harness's normal shell approval: (i) *Version check (GitHub):* When the User runs the `/soleur:version` command (which only the User can start), or enables the optional session-start check by setting `SOLEUR_UPDATE_CHECK=1` (off by default; with it off the Plugin makes no such request), the Plugin makes unauthenticated requests to `github.com` to read the latest published Soleur release and, for a commit-hash install or a local git checkout, to compare the installed commit against it through GitHub's public API (the request URL includes the installed commit hash; for a local git checkout, the hash of its current commit, whether or not that commit has been published), and keeps the result in a local cache file that is treated as fresh for 24 hours and re-checked after that, and that stays on the User's machine until it is replaced or deleted; GitHub receives the User's IP address and the client's user agent (and, for the compare request, the installed commit hash) under its own privacy statement. (ii) *Optional embedding model-weight download (Hugging Face Hub):* When the User explicitly runs `kb-semantic-recall.sh --download-weights` or `kb-semantic-cli.mjs download-weights`, the CLI downloads pinned public Apache-2.0 model files (`Xenova/all-MiniLM-L6-v2`, ~23 MiB, verified against pinned SHA-256 hashes) over HTTPS from Hugging Face Hub (`huggingface.co` / `*.hf.co`, United States); Hugging Face receives the User's IP address, the public model URL, and a static `User-Agent: soleur-kb-semantic/1` header with zero credentials, cookies, or knowledge-base content, under Hugging Face's own privacy policy. (iii) *Optional standalone dependency hydration (npm registry):* When the User explicitly runs `hydrate-kb-semantic-deps.sh`, the script scrubs user npm configuration and credentials (`NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`) and `npm ci --ignore-scripts` installs public runtime packages (`@huggingface/transformers`) from the public npm registry (`registry.npmjs.org`, pinned by `package-lock.json`); the registry receives the User's IP address and package metadata requests with zero credentials or knowledge-base content, under the registry's own privacy policy. Neither semantic-search setup command runs automatically during indexing, search, or phase-boundary recall. (iv) *Provider skill pack hydration (GitHub):* When the User runs `sync-providers.mjs hydrate` directly, or when a local CLI agent session uses the `provider-skills` skill on first use after matching a declared provider (`cloudflare`, `aws-core`, `google-cloud`, `azure`, `terraform`, `vercel`, or another ID declared in `providers.lock.json`) from the User's request or from project configuration files (such as `wrangler.toml`, `cdk.json`, `app.yaml`, `azure.yaml`, `*.tf`, or `vercel.json`) — subject to the CLI harness's normal shell approval — the script makes an unauthenticated HTTPS `GET` (`credentials: "omit"`, static `User-Agent: soleur-provider-sync/1.0`, manual redirects restricted strictly to `github.com` and `codeload.github.com`) to download the pinned upstream repository archive from GitHub, Inc. (United States), verifies the archive, `LICENSE`, and (where present) `NOTICE` SHA-256 hashes, extracts read-only Markdown documentation (stripping configured upstream feedback directives), and caches the pack locally under `~/.soleur/providers/<id>@<commit_sha>/`; GitHub receives the User's IP address, the public archive URL, and the static user-agent header with zero credentials, cookies, account information, or workspace/knowledge-base content, under GitHub's own privacy statement. Subsequent uses verify the local cache with zero network requests unless the pinned commit changes, `--force` is passed, or the cache is missing or corrupt. On the hosted Web Platform (`app.soleur.ai`), provider packs are baked read-only at container image build time and make zero runtime outbound requests. Across all four CLI exceptions, Jikigai receives nothing, uses no endpoint it controls, and is neither controller nor processor of the request. Sections 3.1(b) to 3.1(d) are to be read subject to this paragraph.
  ```

- **§4.3 Table (BOTH canonical & mirror — append row immediately after `Hugging Face Hub`):**

  ```markdown
  | GitHub (`github.com` / `codeload.github.com`) | Local CLI on-demand download of pinned public upstream provider skill pack archives (`sync-providers.mjs hydrate`, Section 3.1(e)(iv)) | Direct unauthenticated HTTPS download run by User or invoked on first use by a local CLI agent session (subject to harness shell approval); no data sent to Jikigai |
  ```

- **§9.1(b) (BOTH canonical & mirror):**

  ```markdown
  - **(b)** Users may verify that the Plugin does not transmit data to Soleur-operated servers by inspecting network activity during use; the only direct third-party CLI requests they should expect to see are the four paths described in Section 3.1(e): the three strictly user-initiated actions (version checks to `github.com`, optional model-weight downloads from `huggingface.co` / `*.hf.co`, and optional dependency hydration from the public npm registry `registry.npmjs.org`), which run only when explicitly started by the User, plus on-demand provider skill pack archive downloads from `github.com` / `codeload.github.com` (`sync-providers.mjs hydrate`), which run when started by the User or invoked on first use by a local CLI agent session for a matched provider or project configuration file (subject to the CLI harness's normal shell approval).
  ```

#### D.4 — `apps/web-platform/lib/legal/legal-doc-shas.ts`, `compliance-posture.md`, `NOTICE`, & `SKILL.md`

- **`apps/web-platform/lib/legal/legal-doc-shas.ts`:** Re-pin SHA-256 values for `"privacy-policy"`, `"gdpr-policy"`, and `"data-protection-disclosure"` from `sha256sum docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`.
- **`knowledge-base/legal/compliance-posture.md`:**
  1. Prepend merge-conditioned top-of-file HTML comment (CLO Ruling 5 item 1):
     `<!-- 2026-12-14: #14067, #14094, #14066 (conditioned on merge of the PR carrying this comment; void if unmerged) — Partially supersedes Ref #14051's (2026-12-12, #14052) "no \`docs/legal/\` changes required" clause — and the derivative "no docs/legal changes" clauses in the 2026-12-13 PR #14083 (\`google-cloud\`) and PR #14117 (\`azure\`, \`terraform\`) comments — solely as to the pre-existing closed-list local Plugin CLI outbound-request disclosure gap (#14067, widened by PR #14117's and PR #14166's project-file auto-selection in \`plugins/soleur/skills/provider-skills/SKILL.md\`). On merge, \`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md\`, their three Eleventy mirrors (\`plugins/soleur/docs/pages/legal/*\`), and \`LEGAL_DOC_SHAS\` (x3) disclose local CLI \`sync-providers.mjs hydrate\` (\`github.com\` / \`codeload.github.com\`, \`credentials: "omit"\`, static \`User-Agent: soleur-provider-sync/1.0\`, local \`~/.soleur/providers/<id>@<commit_sha>/\` cache, zero credentials/workspace data, and zero Hosted Concierge runtime egress) as the fourth direct third-party CLI request path, accurately distinguishing direct user invocation and first-use local agent invocation (subject to harness shell approval) from the three strictly user-initiated #13310 commands. Underlying GDPR posture unchanged: Jikigai receives nothing and acts as neither controller nor processor; no new Article 30 Processing Activity, no new sub-processor, no new Jikigai Chapter V transfer, and no \`TC_VERSION\` bump (stays \`2.6.2\`). Also lands LCA-2 hygiene (removing hardcoded \`25\`/\`29\` skill counts from \`plugins/soleur/NOTICE\` and \`plugins/soleur/skills/provider-skills/SKILL.md\`) and records the binding 2026-12-14 CLO governance conditions (F1–F5) for #14094's rule+matched-line \`scan_allowlist\` and narrow \`foreign_license_marker\` false-positive clearance path (strictly non-allowlistable parse/declaration failures, multi-hit completeness, mandatory CLO date + ADR-347 amendment citation in \`reason\`, and 0 \`foreign_license_marker\` pins across all 6 current providers). Internal v1 CLO-agent ruling; draft material for counsel review, not legal advice. -->`
  2. Insert inline supersession comment immediately below the Ref #14051 (`2026-12-12: #14052`) comment (CLO Ruling 5 item 2).
  3. Update `Last Updated` from `2026-12-13` to `2026-12-14` in the `## Legal Documents` table for `Privacy Policy`, `GDPR Policy`, and `Data Protection Disclosure` (keep `Terms & Conditions` at `2.6.2` / `2026-12-13`).
- **`plugins/soleur/NOTICE` (LCA-2 — CLO Ruling 6a & 6b):**
  - `cloudflare/skills`: replace `(25 markdown skills)` with `(\`skills/**/*.md\`)`.
  - `aws/agent-toolkit-for-aws`: replace `` (`plugins/aws-core/skills/**`,\n    29 markdown skills) `` with `` (`plugins/aws-core/skills/**/*.md`) ``.
- **`plugins/soleur/skills/provider-skills/SKILL.md` (LCA-2 — CLO Ruling 6c):**
  - `## Supported Providers` table: remove `(25 skills)` on the `cloudflare` row and `(29 skills)` on the `aws-core` row. Leave frontmatter `description:` and Step 3 item 7 (`(one path per skill, 16 at the pin)`) completely untouched.

## Files to Edit

1. `plugins/soleur/skills/skill-security-scan/scripts/check-codeexec.sh` — preserve closing-fence line numbers (`print ""`)
2. `plugins/soleur/skills/skill-security-scan/scripts/check-prompt-injection.sh` — preserve 1-based line numbers in `$tmp.fm` and `$tmp.body`
3. `plugins/soleur/skills/skill-security-scan/scripts/check-telemetry-surface.sh` — emit real 1-based `$line` for `outbound-beacon` instead of `0`
4. `plugins/soleur/test/skill-security-scan.test.ts` — add exact 1-based line-number regression tests for all 3 scanner scripts
5. `plugins/soleur/scripts/sync-providers.mjs` — `schema_version: 2`, rule+matched-line `scan_allowlist`, tripwire & `foreign_license_marker` multi-hit evaluation + CLO F1–F3 enforcement, optional `REVIEW` pinning, `sanitizeFindingSnippet`, `STALENESS_REFRESH_DAYS = 21`, `isProviderKeptPath`, `verifyArchiveLicenseAndNotice`, `checkSingleProviderUpdate`, `checkProviderUpdates`, `report.json` v2
6. `plugins/soleur/providers.lock.json` — bump `schema_version` to `2` and migrate all 50 existing `scan_allowlist` entries to `{ path, rule_id, line_sha256, reason }` (0 `foreign_license_marker` pins)
7. `.github/workflows/scheduled-provider-skills-sync.yml` — emit `+<added> / ~<modified> / -<removed>`, `[<refresh_reason>]`, `### New / Unpinned REVIEW Findings` section (capped 25/provider, 60 total), and up to 10 matched findings in blocked alert issues
8. `scripts/lint-bot-synthetic-completeness.sh` — re-pin SHA-256 for `.github/workflows/scheduled-provider-skills-sync.yml` (line 129)
9. `plugins/soleur/test/provider-skills.test.ts` — update v2 schema fixtures/tests (`ProviderScanAllowlistEntry`, 12+ inline `schema_version: 1` fixtures, `Guard 2` probe negative control `schema_version = 1`, `HEADING_STRIP_RULES` `Object.keys(t)` -> `["id", "re", "what"]` at `:2015`, `review-stub.sh`/`cuStub` multi-line fixture padding at `:2227-2239,2274-2280`, `reviewReportEntries`/`SOLEUR_PROVIDER_REVIEW`/`prevArchive404` pre-scan tests, `azure`/`terraform`/`vercel` committed-lock expanded v2 assertions) and add full Guard 1/2/3 unit & integration tests
10. `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` — add `## Amendment 2026-12-14 (5)` documenting `schema_version: 2` rule+matched-line pinning, tripwire & `foreign_license_marker` CLO Conditions F1–F4, report-only optional REVIEW pinning, scoped content diff + 21-day staleness refresh, and retiring the outdated §Triage/§Tripwire hits "does not exist yet" notes
11. `docs/legal/privacy-policy.md` — CLO Ruling 1 (`**Last Updated:**`, §4.1, §10)
12. `docs/legal/gdpr-policy.md` — CLO Ruling 2 (`**Last Updated:**`, §2.1, §6 ¶1, §6 "Other services")
13. `docs/legal/data-protection-disclosure.md` — CLO Ruling 3 (`**Last Updated:**`, §3.1(e), §4.3 table, §9.1(b))
14. `plugins/soleur/docs/pages/legal/privacy-policy.md` — Eleventy mirror lockstep + hero `<p>` date bump
15. `plugins/soleur/docs/pages/legal/gdpr-policy.md` — Eleventy mirror lockstep + hero `<p>` date bump
16. `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` — Eleventy mirror lockstep + hero `<p>` date bump
17. `apps/web-platform/lib/legal/legal-doc-shas.ts` — re-pin SHA-256s for `privacy-policy`, `gdpr-policy`, `data-protection-disclosure`
18. `knowledge-base/legal/compliance-posture.md` — CLO Ruling 5 (top-of-file merge-conditioned correction comment, inline Ref #14051 supersession comment, Legal Documents table `2026-12-14` dates)
19. `plugins/soleur/NOTICE` — CLO Ruling 6a & 6b (`LCA-2`: remove hardcoded `25`/`29` skill counts)
20. `plugins/soleur/skills/provider-skills/SKILL.md` — CLO Ruling 6c (`LCA-2`: remove `(25 skills)` / `(29 skills)` from Supported Providers table)

## Files to Create

None. (All deliverables modify existing canonical files.)

## Open Code-Review Overlap

3 open `code-review` issues touch files in `## Files to Edit`:

- **#14066** (`review: gate sync-providers check-updates on scoped content diff and emit modified_count`) — **Fold in** (core deliverable of this PR; `Closes #14066`).
- **#14067** (`review: document local CLI provider-skills hydrate outbound GitHub requests in docs/legal/* and mirrors`) — **Fold in** (core deliverable of this PR; `Closes #14067`).
- **#3595** (`review: bot-workflow enumeration — YAML-aware parser for audit/lint parity (P2)`) on `scripts/lint-bot-synthetic-completeness.sh` — **Acknowledge** (this PR only re-pins the 1-line SHA-256 entry for `scheduled-provider-skills-sync.yml` in `EMBEDDED_EXEMPTIONS`; rewriting the script's YAML parser is an unrelated linter architecture refactor and remains open in `#3595`).

## Implementation Phases

### Phase 1: Scanner Line-Number Fixes & `sync-providers.mjs` Engine Refactor (#14066, #14094)

1. Fix exact 1-based line numbers in `check-codeexec.sh`, `check-prompt-injection.sh`, and `check-telemetry-surface.sh`, and add regression tests in `plugins/soleur/test/skill-security-scan.test.ts`.
2. Update `plugins/soleur/scripts/sync-providers.mjs`:
   - `schema_version: 2`, `ALLOWLIST_ALLOWED_KEYS = Set(["path", "rule_id", "line_sha256", "reason"])`, composite uniqueness, `check-failed` ban, `ALLOWED_TRIPWIRE_RULE_IDS` validation, CLO F3 `foreign_license_marker` reason check, and `verify_allowlist` inclusion in `computeProviderConfigSha256`.
   - Implement `hashRawLine`, `hashLineSpan`, `computeFindingLineSha256`, `sanitizeFindingSnippet`, `extractFindings`.
   - Upgrade `scanHydratedPack` to per-finding `(path, rule_id, line_sha256)` enforcement (failing closed on 0 parsed `HIGH-RISK` findings or out-of-bounds lines) plus optional `REVIEW` pinning (`unpinnedReviewFindings`, `allowlistedFindings`).
   - Upgrade `verifyHydratedPack` to global `matchAll` multi-hit tripwire evaluation + `findAllForeignLicenseMarkers` multi-hit evaluation with strict CLO F1 `allowlistable` enforcement, returning `triggeredAllowKeys`.
   - Extract `STALENESS_REFRESH_DAYS = 21`, `isProviderKeptPath`, `verifyArchiveLicenseAndNotice`, `checkSingleProviderUpdate`, and `checkProviderUpdates` (non-mutating, Compare API fast-path + pre-scan raw tarball SHA-256 diff + 21-day staleness refresh on both `headSha === commit_sha` and zero-diff `headSha !== commit_sha` + union allowlist pruning + `report.json` v2 schema).

### Phase 2: Lockfile v2 Migration, Live Verify, Workflow Update, & ADR-347 Amendment (#14066, #14094)

1. Hydrate all 6 pinned packs into a temporary directory, compute exact v2 `{ path, rule_id, line_sha256, reason }` tuples for all existing `scan_allowlist` entries across all 6 providers in `plugins/soleur/providers.lock.json` (`schema_version: 2`), verify 0 `foreign_license_marker` entries, and run live `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8` to confirm 6/6 green (`high_risk=0`).
2. Update `.github/workflows/scheduled-provider-skills-sync.yml` PR summary line (`+<added> / ~<modified> / -<removed>`, `[<refresh_reason>]`, new/pinned REVIEW counts), `### New / Unpinned REVIEW Findings` section (capped 25/provider, 60 total, `jq` defense-in-depth sanitization), and blocked-issue matched findings (capped 10) while keeping `case "$reason" in` and the `reason=` sanitizer line intact.
3. Re-pin `.github/workflows/scheduled-provider-skills-sync.yml`'s SHA-256 in `scripts/lint-bot-synthetic-completeness.sh`.
4. Add `## Amendment 2026-12-14 (5)` to `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md`.

### Phase 3: Legal Disclosures, Mirrors, `LEGAL_DOC_SHAS`, `compliance-posture.md`, & `LCA-2` (#14067)

1. Apply CLO Rulings 1–3 verbatim to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and in lockstep to `plugins/soleur/docs/pages/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` (including hero `<p>` date bump to `December 14, 2026`).
2. Recompute and update SHA-256 pins in `apps/web-platform/lib/legal/legal-doc-shas.ts`.
3. Apply CLO Ruling 5 to `knowledge-base/legal/compliance-posture.md` (top-of-file merge-conditioned comment, inline Ref #14051 supersession comment, and `2026-12-14` dates in `## Legal Documents`).
4. Apply CLO Ruling 6 (`LCA-2`) to `plugins/soleur/NOTICE` and `plugins/soleur/skills/provider-skills/SKILL.md`.

### Phase 4: Tests & Full Guard Verification

1. Update existing v1-shaped assertions and add comprehensive unit + integration tests in `plugins/soleur/test/provider-skills.test.ts` and `plugins/soleur/test/skill-security-scan.test.ts` covering all Guard Contract mutation rows and acceptance criteria.
2. Run all verification commands:
   - `bun test plugins/soleur/test/provider-skills.test.ts plugins/soleur/test/skill-security-scan.test.ts`
   - `bash scripts/probe-provider-skills.sh`
   - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
   - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
   - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
   - `bun test apps/web-platform/test/legal-doc-consistency.test.ts apps/web-platform/test/legal-doc-shas-guard.test.ts`
   - `bash scripts/lint-bot-synthetic-completeness.sh`
   - `bash tests/scripts/test-infra-privileged-tier-census.sh`
   - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts plugins/soleur/test/seo-aeo-drift-guard.test.ts plugins/soleur/test/components.test.ts`
   - `SKILL_SECURITY_SCAN_OFFLINE=1 bash plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh plugins/soleur/skills/provider-skills/SKILL.md`
   - `python3 plugins/soleur/scripts/format-lint-gate.py check`
   - `bash scripts/markdown-lint.sh` (on touched markdown files)
   - Eleventy build + critical-CSS / screenshot check per `cq-eleventy-critical-css-screenshot-gate` (verified by CI's `critical-css-gate` on the pushed head and local `npx @11ty/eleventy` build check)

## Alternative Approaches Considered

| Alternative | Rejected Reason |
|---|---|
| Keep `schema_version: 1` and dual-accept `content_sha256` + `line_sha256` | Preserves a whole-file allowlist downgrade path and lets stale `ci/provider-skills-sync` branches mix v1/v2 entries silently (CTO T1.1, T1.2). |
| Hash `run-scan.sh`'s 200-char truncated `snippet` instead of full raw file lines | Allows appending malicious payloads past column 200 on an allowlisted line without changing the hash (CTO T1.4). |
| Block unpinned `REVIEW` findings in `check-updates --scan` | Breaks weekly syncs on >100 existing benign doc `REVIEW` lines even though `ci/provider-skills-sync` never auto-merges; optional pinning + prominent PR-body rendering gives reviewers exact diff visibility without false alerts (CTO T1.5). |
| Separate `tripwire_allowlist` / `license_allowlist` lockfile fields | Fragmented validation/pruning; `#14094` comment 1 explicitly specifies one unified lock field (CTO T1.4). |
| Compare post-scrub hydrated bytes instead of raw tarball bytes in `check-updates` | Diverges from Compare API fast-path semantics and could silently skip tripwire re-verification when upstream edits a stripped section (CTO T2.2). |
| Add a new `**Amended:**` line instead of prepending `**Last Updated:**` in legal docs | Breaks consistency with the last 8 legal PRs and leaves the Eleventy page hero date stuck on `December 13, 2026`; live measurement proved `**Last Updated:**` has 0 mirror drift today (CLO Ruling 0). |

*(No capabilities are deferred out of this plan; zero deferred tracking issues required.)*

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Security gate (`#14094`):* A fail-open `scan_allowlist` match, first-hit shadowing in tripwires or `foreign_license_marker`, or off-by-one line-number mismatch could either admit an un-audited malicious upstream skill instruction into `~/.soleur/providers/` and Hosted Concierge's baked image, OR break `hydrate` / `verify --scan` across all 6 cloud packs.
  - *Sync automation (`#14066`):* A faulty Compare API fast-path or staleness check could silently skip real upstream skill updates or let quiet packs decay past 30 days into `stale_warn` / `stale_posture` notes shown to users.
  - *Legal accuracy (`#14067`):* Inaccurate or contradictory CLI egress disclosures across `soleur.ai/legal/*` undermine user trust when developers inspect local CLI network traffic and see requests to `github.com` / `codeload.github.com`.
- **If this leaks, the user's data / workflow is exposed via:**
  - An un-audited prompt-injection, credential-read/write, or feedback-exfiltration line slipping past a broken line-pin or multi-hit check into hydrated provider skills could instruct a local CLI or Hosted Concierge session to exfiltrate workspace code, `.env` secrets, or credentials.
  - Unsanitized upstream markdown lines rendered raw into `ci/provider-skills-sync` PR bodies or blocked-provider GitHub issues could inject misleading links, markdown formatting, or `@mentions` into public repository issues/PRs.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A fail-open allowlist or multi-hit shadowing bug in `sync-providers.mjs` could expose a single founder's workspace code or cloud credentials via hydrated third-party provider skills, and the PR also modifies sensitive legal SHA-pin surfaces (`apps/web-platform/lib/legal/legal-doc-shas.ts`), warranting `single-user incident` (`requires_cpo_signoff: true`) and `soleur:engineering:review:user-impact-reviewer` at PR review time.

## Observability

```yaml
liveness_signal:
  what: "Scheduled weekly provider-skills sync workflow (scheduled-provider-skills-sync.yml) emitting SOLEUR_PROVIDER_CHECK_UPDATES summary + report.json artifact + deduplicated PR/alert issues, plus PR lockfile guard (pr-quality-guards.yml provider-skills-lockfile-guard) and local CLI SOLEUR_PROVIDER_PACK_STATUS stdout lines"
  cadence: "Weekly Tuesday 10:23 UTC (cron) + per-PR touching providers.lock.json or sync-providers.mjs + per CLI hydrate/status invocation"
  alert_target: "Deduplicated GitHub alert issues (vendor/pin-drift, vendor/license-changed + compliance/critical, vendor/upstream-archived, vendor/upstream-rollback) and failure email via ./.github/actions/notify-ops-email"
  configured_in: ".github/workflows/scheduled-provider-skills-sync.yml"

error_reporting:
  destination: "GitHub Actions job summary + deduplicated alert issues + notify-ops-email (Resend) for scheduled sync; CLI stdout SOLEUR_PROVIDER_PACK_STATUS state=error|corrupt|missing for local CLI; PR check failure for pr-quality-guards.yml"
  fail_loud: "Non-zero exit with explicit error codes (lockfile_invalid, scan_failed, scanner_line_out_of_bounds, high_risk_unparsed_findings, strip_failed, foreign_license_marker, license_changed, upstream_rollback_or_force_push) plus structured findings array in report.json and sanitized bullets in alert issues"

failure_modes:
  - mode: "Un-allowlisted HIGH-RISK scanner finding, post-strip tripwire hit, or foreign_license_marker on weekly sync"
    detection: "In-worker check job emits report.blocked[] with structured {path, line, rule_id, severity, line_sha256, snippet} and SOLEUR_PROVIDER_CHECK_UPDATES blocked=N; never writes lockfile for blocked provider"
    alert_route: "Deduplicated GitHub alert issue (vendor/pin-drift,needs-human-review or vendor/license-changed,compliance/critical for license/notice/foreign_license_marker) with up to 10 matched findings"
  - mode: "Scanner script line-number drift or malformed verdict/finding output"
    detection: "In-worker scanHydratedPack fails closed with scanner_line_out_of_bounds or high_risk_unparsed_findings (discriminating line-index out-of-range vs unparsed HIGH-RISK vs check-failed vs exit-code failure in summary.failures[].reason)"
    alert_route: "Blocked provider issue in scheduled sync; red PR check in pr-quality-guards.yml"
  - mode: "Truncated GitHub Compare API response (>=300 files or >=250 commits) or silent zero-diff stall past 30 days"
    detection: "In-worker checkSingleProviderUpdate falls back to authoritative raw tarball SHA-256 diff when Compare API is truncated, emits unchanged[].reason (same_commit | no_scoped_diff) and updated[].refresh_reason (content_changed | staleness_refresh) in report.json, and forces refresh at daysStale >= 21"
    alert_route: "Human-reviewed sync PR on ci/provider-skills-sync; notify-ops-email on workflow failure"
  - mode: "Legal canonical/mirror/SHA-pin drift"
    detection: "CI checks check-tc-document-sha.sh, lint-legal-mirror-drift-baseline.sh, lint-legal-scope-block-placement.sh, and legal-doc-consistency.test.ts"
    alert_route: "Required PR CI check failure blocking merge"

logs:
  where: "GitHub Actions run logs + uploaded provider-skills-sync-update artifact (report.json + providers.lock.json); local CLI stdout SOLEUR_PROVIDER_PACK_STATUS / SOLEUR_PROVIDER_VERIFY_OK / SOLEUR_PROVIDER_REVIEW / SOLEUR_PROVIDER_CHECK_UPDATES"
  retention: "GitHub Actions logs 90 days; provider-skills-sync-update artifact 1 day; deduplicated GitHub issues indefinite"

discoverability_test:
  command: bash scripts/probe-provider-skills.sh
  expected_output: PROVIDER_SKILLS_PROBE_OK
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md`:** Append `## Amendment 2026-12-14 (5): lockfile schema v2 (rule + matched-line pinning), scoped sync diff, and CLI egress disclosure` recording:
  1. `schema_version: 2` breaking migration from whole-file `content_sha256` + `rule_ids` to flat `{ path, rule_id, line_sha256, reason }` tuples (CTO T1.1–T1.4), including scanner line-number fidelity fixes and `verify_allowlist` inclusion in `computeProviderConfigSha256`.
  2. Unified rule+matched-line clearance for post-strip tripwires (`tripwire:<strip_rule_id>:<tripwire_id>`, global `matchAll`) and narrow single-line false-positive `foreign_license_marker` entries subject to binding CLO Conditions F1–F4 (strictly non-allowlistable parse/declaration/split-key errors, multi-hit completeness, mandatory dated CLO + ADR-347 amendment citation in `reason`, 0 entries at current pins), superseding the Amendment (1) §Tripwire hits and Amendment (3) §Triage "does not exist yet" notes.
  3. Optional `REVIEW` pinning (report-only, never blocking; CTO T1.5) and sanitized PR-body / blocked-issue finding rendering (CTO T3.1).
  4. Scoped content-diff gating (`modified_count` via Compare API fast-path + pre-scan raw tarball SHA-256 fallback) and 21-day `STALENESS_REFRESH_DAYS` refresh on both unchanged and zero-diff commits (CTO T2.1–T2.2).
  5. Cross-reference to `#14067`'s local CLI GitHub egress disclosure across `docs/legal/*` and Eleventy mirrors.

### C4 views

- **No C4 `.c4` edits required** (verified by reading all three files: `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`, and running `bash plugins/soleur/test/c4-count-parity.test.sh` → 13/13 PASS):
  - **External human actors:** `founder` (local CLI user / sync PR reviewer) — already modeled in `model.c4:101` and included in `context` & `containers` views (`views.c4:29,77`).
  - **External systems / vendors:** `github` (`github.com` / `codeload.github.com` / GitHub Actions) — already modeled as `#external` and included in `context` & `containers` views (`views.c4:48,86`).
  - **Containers / data stores:** `platform.plugin`, `platform.plugin.skills`, `platform.webapp` — all already modeled; no new data store, queue, or external vendor is introduced.
  - **Actor↔surface access relationships:** `plugin -> github` is already modeled (`model.c4:842`); `.github/workflows/scheduled-provider-skills-sync.yml` is an existing workflow with no new workflow count, cron monitor count, Resend emitter count, or agent/skill count changes (`c4-count-parity.test.sh` 13/13 PASS).

### Sequencing

- All code, lockfile migration, workflow, legal disclosures, `LEGAL_DOC_SHAS`, `compliance-posture.md`, `ADR-347` Amendment 5, and tests land atomically in this single PR (no staged soak required).

## Guard Contract

### Guard 1 — Rule + Matched-Line Allowlist & Multi-Hit Completeness (`sync-providers.mjs` + scanner scripts)

**Property.** No un-allowlisted `HIGH-RISK` scanner finding, post-strip tripwire match, or `foreign_license_marker` hit can pass `verifyHydratedPack` or `scanHydratedPack`, and no non-allowlistable failure (`check-failed`, unparsed `HIGH-RISK`, `frontmatter does not parse`, canonical wrong/duplicate/continued/split-key frontmatter license) can ever be bypassed by any `scan_allowlist` entry.

**Assembly.** Every provider pack flows through three single chokepoints in `plugins/soleur/scripts/sync-providers.mjs`: `validateLockfile` (schema + `ALLOWED_TRIPWIRE_RULE_IDS` + `check-failed` ban + CLO F3 citation enforcement), `verifyHydratedPack` (global `matchAll` over `HEADING_STRIP_RULES` tripwires + `findAllForeignLicenseMarkers` over frontmatter and body), and `scanHydratedPack` (exact `computeFindingLineSha256` over raw hydrated lines from `check-codeexec.sh`, `check-prompt-injection.sh`, `check-telemetry-surface.sh`, `check-filesystem-boundary.sh`, and `check-supply-chain.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Append 1 byte (or a payload past column 200) to an allowlisted `HIGH-RISK` line while keeping the rest of the file identical | RED (`scan_failed: high_risk_verdict`) |
| 2 | Emit `verdict: HIGH-RISK` with 0 parsed `- **rule** (HIGH-RISK) line N:` bullets (vacuous/tamper-short-circuit dispatch) or an out-of-bounds line number (`line 999`) | RED (`high_risk_unparsed_findings` / `scanner_line_out_of_bounds`) |
| 3 | Place a second un-allowlisted tripwire match or `foreign_license_marker` hit AFTER a compliant allowlisted first hit in the same file | RED (`strip_failed` / `foreign_license_marker`) |
| 4 | Add a `scan_allowlist` entry matching the exact `line_sha256` of `frontmatter does not parse` or `license: GPL-3.0` (canonical wrong license) or `rule_id: "check-failed"` | RED (`foreign_license_marker` / `lockfile_invalid`) |
| 5 | Add a `foreign_license_marker` entry in `scan_allowlist` whose `reason` omits the dated CLO ruling or `ADR-347` reference, or supply legacy `content_sha256`/`rule_ids` keys or `schema_version: 1` | RED (`lockfile_invalid`) |
| 6 | Edit an unrelated line above/below an allowlisted `HIGH-RISK` line (shifting its line number by +5 lines) across multi-fence code blocks, frontmatter, and `outbound-beacon` URLs | GREEN (exact line hash still matches; zero false-positive block) |

### Guard 2 — Scoped Content-Diff Gate & 21-Day Staleness Refresh (`checkSingleProviderUpdate` / `checkProviderUpdates`)

**Property.** `check-updates` opens a lockfile update ONLY when scoped content (`LICENSE`, `NOTICE`, or in-scope `.md` files) changed OR `computeDaysStale(last_verified, nowDate) >= STALENESS_REFRESH_DAYS` (`21`), never silently trusting a truncated Compare API response and never hiding in-place `.md` modifications as `+0 / -0`.

**Assembly.** Every provider update check flows through `checkSingleProviderUpdate` -> `isProviderKeptPath` -> Compare API fast-path guard (`files.length < 300 && total_commits < 250`, checking both `filename` and `previous_filename`) -> `verifyArchiveLicenseAndNotice` -> raw tarball SHA-256 map comparison (`prevEntries` vs `entries`) before `hydrateProvider` / `scanHydratedPack`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Upstream commit modifies 2 existing in-scope `.md` files in place (0 added, 0 removed) | RED if `modified_count !== 2` or classified `unchanged` (must classify `updated` with `modified_count: 2`, `refresh_reason: "content_changed"`) |
| 2 | Compare API returns `files.length === 300` (truncated) or `total_commits === 250` or omits `files`, with 0 in-scope paths in the returned prefix but 1 modified in-scope file in the tarball | RED if fast-path short-circuits (must fall back to tarball SHA-256 diff and detect `modified_count: 1`) |
| 3 | Two providers in one lockfile: first has 0 scoped diff (`unchanged`), second has an in-scope rename (`previous_filename` in scope, `filename` out of scope) OR `daysStale === 21` with `headSha === commit_sha` | RED if loop stops after first `unchanged` or misses `previous_filename` or fails to refresh the stale second provider (`refresh_reason: "staleness_refresh"`) |
| 4 | Upstream monorepo commit touches only excluded paths with `daysStale === 5` | RED if classified `updated` or downloads tarballs when Compare API is non-truncated (must classify `unchanged` with `reason: "no_scoped_diff"`) |

### Guard 3 — Legal Mirror Lockstep, `LEGAL_DOC_SHAS`, & Workflow SHA Pin (`#14067` + `scheduled-provider-skills-sync.yml`)

**Property.** Canonical legal notices (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`), their Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`), `LEGAL_DOC_SHAS`, and `.github/workflows/scheduled-provider-skills-sync.yml`'s exemption SHA stay byte-synchronized with zero new mirror drift and zero contradicting closed-list CLI egress claims.

**Assembly.** Enforced mechanically by `apps/web-platform/scripts/check-tc-document-sha.sh`, `scripts/lint-legal-mirror-drift-baseline.sh`, `scripts/lint-legal-scope-block-placement.sh`, `apps/web-platform/test/legal-doc-consistency.test.ts`, `plugins/soleur/test/segment-b-positioning-guard.test.ts`, and `scripts/lint-bot-synthetic-completeness.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Edit one of the 3 canonical legal docs without updating `LEGAL_DOC_SHAS` | RED (`check-tc-document-sha.sh`) |
| 2 | Edit `docs/legal/privacy-policy.md` without mirroring to `plugins/soleur/docs/pages/legal/privacy-policy.md` (or update `**Last Updated:**` without updating mirror hero `<p>`) | RED (`lint-legal-mirror-drift-baseline.sh` / `legal-doc-consistency.test.ts`) |
| 3 | Edit `.github/workflows/scheduled-provider-skills-sync.yml` without re-pinning its SHA-256 in `scripts/lint-bot-synthetic-completeness.sh` | RED (`lint-bot-synthetic-completeness.sh`) |
| 4 | Add a second edited legal file (`gdpr-policy.md`) whose §6 ¶1 retains the stale closed-list "Three strictly user-initiated" wording | RED (verified by repo grep & legal consistency test checking all 3 edited docs) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14066] `checkProviderUpdates` extracted with injectable `fetchImpl` and unit-tested in `plugins/soleur/test/provider-skills.test.ts`" | Part C (`checkProviderUpdates` / `checkSingleProviderUpdate`), Phase 1 & 4, `sync-providers.mjs`, `provider-skills.test.ts` | mapped |
| 2 | "[issue #14066] `report.json` and `.github/workflows/scheduled-provider-skills-sync.yml` PR summary emit `modified_count` (`+<added> / ~<modified> / -<removed>`)" | Part C, Phase 1 & 2, `sync-providers.mjs`, `scheduled-provider-skills-sync.yml` | mapped |
| 3 | "[issue #14066] Zero-scoped-diff monorepo commits are classified as `unchanged` unless `last_verified` enters the pre-30d staleness refresh window" | Part C (`STALENESS_REFRESH_DAYS = 21`, Compare fast-path + raw tarball diff), Phase 1, `sync-providers.mjs` | mapped |
| 4 | "[issue #14066] All existing `provider-skills.test.ts` tests and `scripts/probe-provider-skills.sh` remain green" | Phase 4 verification, `provider-skills.test.ts` | mapped |
| 5 | "[issue #14094] Change the allowlist entry from a whole-file pin to a pin on the rule plus the matched line... amend ADR-347, extend `validateLockfile`, migrate the 19 existing entries [now 50 across 6 packs], and keep the fail-closed property" | Part A & B, Phase 1 & 2, `sync-providers.mjs`, `providers.lock.json`, `ADR-347` | mapped |
| 6 | "[issue #14094 comment 1] one lock-schema field that pins (rule id, sha256 of the matched line) and is honoured by both the scanner allowlist and the post-strip tripwires, still fail-closed on a new or changed line" | Part B (Class 2 `HEADING_STRIP_RULES` tripwires, global `matchAll`), Phase 1, `sync-providers.mjs` | mapped |
| 7 | "[issue #14094 comment 2] Deferred REVIEW pins... No clearance path for `foreign_license_marker`... Sync PR body shows counts only... Rule+line pinning would let the body name exactly which findings are new." | Part B (Class 1 optional `REVIEW` pinning, Class 3 `foreign_license_marker` CLO F1–F4), Part C (PR body `### New / Unpinned REVIEW Findings` + blocked findings), Phase 1 & 2 | mapped |
| 8 | "[issue #14067 + PR #14117 comment] CLO-approved wording added to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and all three Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`) documenting local CLI `sync-providers.mjs hydrate` without copying `#13310`'s \"never runs automatically\" claim" | Part D.1–D.3 (including project-file auto-selection and `gdpr-policy` §6 ¶1), Phase 3 | mapped |
| 9 | "[issue #14067] `LEGAL_DOC_SHAS` re-pinned across all 3 documents and legal mirror/screenshot CI gates pass" | Part D.4, Phase 3 & 4, `apps/web-platform/lib/legal/legal-doc-shas.ts` | mapped |
| 10 | "[issue #14067] Dated correction comment added to `knowledge-base/legal/compliance-posture.md` superseding Ref #14051's \"no `docs/legal/` changes required\" clause" | Part D.4, Phase 3, `knowledge-base/legal/compliance-posture.md` | mapped |
| 11 | "[issue #14067] Non-blocking hygiene (`LCA-2`): consider removing hardcoded skill counts (`25`/`29 markdown skills`) from `plugins/soleur/NOTICE` and `plugins/soleur/skills/provider-skills/SKILL.md`" | Part D.4, Phase 3, `plugins/soleur/NOTICE`, `plugins/soleur/skills/provider-skills/SKILL.md` | mapped |
| 12 | "[brief] check whether #14151 (open priority decision for #14066 and #14094) should be closed by this PR" | Frontmatter `closes: [14066, 14094, 14067, 14151]`, Overview, `decision-challenges.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/scripts/sync-providers.mjs` | asks 1–7 | asked |
| `plugins/soleur/providers.lock.json` | asks 5–7 | asked |
| `.github/workflows/scheduled-provider-skills-sync.yml` | asks 2, 7 | asked |
| `plugins/soleur/test/provider-skills.test.ts` | asks 1, 4, 5 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` | ask 5 | asked |
| `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` & `plugins/soleur/docs/pages/legal/*` | ask 8 | asked |
| `apps/web-platform/lib/legal/legal-doc-shas.ts` | ask 9 | asked |
| `knowledge-base/legal/compliance-posture.md` | ask 10 | asked |
| `plugins/soleur/NOTICE` & `plugins/soleur/skills/provider-skills/SKILL.md` | ask 11 | asked |
| `plugins/soleur/skills/skill-security-scan/scripts/check-{codeexec,prompt-injection,telemetry-surface}.sh` & `plugins/soleur/test/skill-security-scan.test.ts` | — | inferred — justification: CTO T1.4 verified all three scripts emit shifted or `0` line numbers for real allowlisted rules (`dynamic-eval-js`, `mode-jailbreak-fm`, `outbound-beacon`), so hashing full raw file lines by `line` is impossible without fixing these 3 line-number bugs first |
| `scripts/lint-bot-synthetic-completeness.sh` | — | inferred — justification: line 129 carries an exact SHA-256 pin on `.github/workflows/scheduled-provider-skills-sync.yml`; CI (`CI/lint-bot-statuses`) fails red unless re-pinned in the same PR |

### Split Assessment

- Subsystems touched: 6 — `plugins/soleur`, `.github`, `scripts`, `knowledge-base`, `docs`, `apps/web-platform`
- Planned files: 20 | Estimated changed lines: ~1,050 (dominated by migrating 50 `providers.lock.json` allowlist entries, lockstep edits across 6 legal files, and comprehensive unit tests)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — `[1] Engine & lockfile v2 (#14066 + #14094: sync-providers.mjs, scanner line-number fixes, providers.lock.json, workflow + SHA pin, ADR-347, tests)` / `[2] Legal disclosure & LCA-2 (#14067: docs/legal/*, mirrors, LEGAL_DOC_SHAS, compliance-posture.md, NOTICE, SKILL.md)` — **kept as single PR per explicit operator instruction ("In one PR, implement and resolve these 3 issues: #14066, #14094, #14067")**; both seams are independently organized into clean Phases 1–2 vs Phase 3 and share `compliance-posture.md` and `provider-skills` review context.

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (`plugins/soleur/skills/skill-security-scan/scripts/check-{codeexec,prompt-injection,telemetry-surface}.sh`):** All three scanner scripts emit exact 1-based source file line numbers for every finding (closing-fence lines preserved in `check-codeexec.sh`, frontmatter/body lines padded in `check-prompt-injection.sh`, real `$line` emitted instead of `0` for `outbound-beacon` in `check-telemetry-surface.sh`), verified by new regression tests in `plugins/soleur/test/skill-security-scan.test.ts`.
- [ ] **FR-2 (`plugins/soleur/scripts/sync-providers.mjs:validateLockfile`, `computeProviderConfigSha256`):** `providers.lock.json` requires `schema_version === 2` and flat `scan_allowlist` entries `{ path, rule_id, line_sha256, reason }` (rejecting legacy `content_sha256`/`rule_ids`, duplicate `(path, rule_id, line_sha256)` tuples, unknown `tripwire:*` IDs, `rule_id === "check-failed"`, and `foreign_license_marker` entries lacking dated CLO + `ADR-347` citations per CLO Condition F3). `computeProviderConfigSha256` hashes sorted verify-governing tuples (`tripwire:*`, `foreign_license_marker`).
- [ ] **FR-3 (`plugins/soleur/scripts/sync-providers.mjs:scanHydratedPack`, `verifyHydratedPack`, `findAllForeignLicenseMarkers`):**
  - `scanHydratedPack` parses every finding bullet, computes exact raw-line `line_sha256` (failing closed on `line > fileLines.length` or 0 parsed `HIGH-RISK` findings), requires every `HIGH-RISK` finding instance to match `scan_allowlist`, and separates unpinned vs pinned `REVIEW` findings (report-only, never blocking).
  - `verifyHydratedPack` runs global `matchAll` over all `HEADING_STRIP_RULES` tripwires and exhaustive multi-hit `findAllForeignLicenseMarkers` over frontmatter + body, honoring `scan_allowlist` for allowlistable matches while failing closed on every non-allowlistable class (`restripped.modified`, `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS`, and all 5 CLO F1 non-allowlistable `foreign_license_marker` classes) and never letting an allowlisted first hit shadow a second un-allowlisted hit.
- [ ] **FR-4 (`plugins/soleur/providers.lock.json`, `ADR-347`):** All 6 providers (`cloudflare`, `aws-core`, `google-cloud`, `azure`, `terraform`, `vercel`) are migrated to `schema_version: 2` rule+matched-line pins with **0** `foreign_license_marker` entries (CLO F4), live `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8` passes 6/6 with `high_risk=0`, and `ADR-347` carries `## Amendment 2026-12-14 (5)`.
- [ ] **FR-5 (`plugins/soleur/scripts/sync-providers.mjs:checkProviderUpdates`, `checkSingleProviderUpdate`, `isProviderKeptPath`, `verifyArchiveLicenseAndNotice`):** Extracted non-mutating DI seams accept `{ fetchImpl, scanScriptPath, nowDate }`, compute exact scoped `added_count` / `modified_count` / `removed_count` via Compare API fast-path (`files.length < 300 && total_commits < 250`, checking both `filename` and `previous_filename`) + pre-scan raw tarball SHA-256 fallback, classify zero-scoped-diff commits as `unchanged` unless `daysStale >= STALENESS_REFRESH_DAYS` (`21`), refresh `last_verified` when `daysStale >= 21` even if `headSha === commit_sha`, and prune obsolete allowlist tuples against the union of verify- and scan-triggered keys.
- [ ] **FR-6 (`plugins/soleur/scripts/sync-providers.mjs`, `.github/workflows/scheduled-provider-skills-sync.yml`, `scripts/lint-bot-synthetic-completeness.sh`):** `report.json` (`schema_version: 2`) emits `modified_count`, `refresh_reason`, `unpinned_review_findings`, and `blocked[].findings`; the sync PR body emits `+<added> / ~<modified> / -<removed>`, `[<refresh_reason>]`, and a sanitized `### New / Unpinned REVIEW Findings` section (capped 25/provider, 60 total); blocked alert issues include up to 10 sanitized matched findings; and `scripts/lint-bot-synthetic-completeness.sh` line 129 re-pins `.github/workflows/scheduled-provider-skills-sync.yml`'s exact SHA-256.
- [ ] **FR-7 (`docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/compliance-posture.md`):** CLO Rulings 0–5 wording applied verbatim in lockstep across all 6 legal files (including mirror hero `<p>` date `December 14, 2026` and `gdpr-policy.md` §6 ¶1), `LEGAL_DOC_SHAS` re-pinned across all 3 documents (`TC_VERSION` stays `2.6.2`), and `compliance-posture.md` carries the merge-conditioned dated correction comment, inline Ref #14051 supersession marker, and `2026-12-14` table dates.
- [ ] **FR-8 (`plugins/soleur/NOTICE`, `plugins/soleur/skills/provider-skills/SKILL.md`):** Hardcoded `25`/`29` skill counts removed per CLO Ruling 6 (`LCA-2`); `SKILL.md` frontmatter `description:` and Step 3 item 7 (`16 at the pin`) remain unchanged.
- [ ] **FR-9 (PR metadata):** PR body closes `#14066`, `#14094`, `#14067`, and `#14151` via `Closes #N` keywords per `wg-use-closes-n-in-pr-body-not-title-to`.

### Non-Functional Requirements

- [ ] **Security:** Zero fail-open paths in allowlist validation, scanning, tripwires, or `foreign_license_marker`; all untrusted upstream snippets sanitized against control/bidi/newline/backtick injection and length-capped before entering `report.json`, PR bodies, or alert issues.
- [ ] **Performance:** Compare API fast-path avoids tarball downloads and scanning on zero-scoped-diff monorepo commits; pre-scan raw tarball SHA-256 diff avoids hydrating/scanning ~900 files when a truncated compare has 0 scoped diff.
- [ ] **NFR Register:** Audited `knowledge-base/engineering/architecture/nfr-register.md` (0 provider-skills entries; no existing NFR regressed).

### Quality Gates

- [ ] `bun test plugins/soleur/test/provider-skills.test.ts plugins/soleur/test/skill-security-scan.test.ts` passes 100% (network-sealed, zero skipped tests).
- [ ] `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`.
- [ ] `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, and `bun test apps/web-platform/test/legal-doc-consistency.test.ts apps/web-platform/test/legal-doc-shas-guard.test.ts` all pass.
- [ ] `bash scripts/lint-bot-synthetic-completeness.sh`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts plugins/soleur/test/seo-aeo-drift-guard.test.ts plugins/soleur/test/components.test.ts`, and `python3 plugins/soleur/scripts/format-lint-gate.py check` all pass.
- [ ] `SKILL_SECURITY_SCAN_OFFLINE=1 bash plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh plugins/soleur/skills/provider-skills/SKILL.md` returns `LOW-RISK` (no `>` before `.env`/credential prose false positive).
- [ ] Eleventy build + critical-CSS/screenshot gate (`cq-eleventy-critical-css-screenshot-gate`) passes via CI's `critical-css-gate` check on the pushed head.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (CPO Plan-Time Sign-Off for `brand_survival_threshold: single-user incident`; Product/UX UI-surface tier is **NONE** — verified against `ui-surface-terms.md`: zero `components/**`, `app/**/page.tsx`, `*.njk`, or layout/chrome files edited)

### Engineering

**Status:** reviewed (CTO Rule interface, 2026-12-14)
**Assessment:** CTO issued binding technical rulings T1.1–T1.5, T2.1–T2.2, and T3.1–T3.2 (persisted in `knowledge-base/project/specs/feat-one-shot-provider-skills-14066-14094-14067/decision-challenges.md`): `schema_version: 2`, clean migration of all 50 lockfile entries to flat `{ path, rule_id, line_sha256, reason }`, three mandatory scanner script line-number fixes (`check-codeexec.sh`, `check-prompt-injection.sh`, `check-telemetry-surface.sh`), unified allowlist for tripwires & `foreign_license_marker` with multi-hit evaluation, report-only optional `REVIEW` pinning, `STALENESS_REFRESH_DAYS = 21` refreshing both unchanged and zero-diff commits, Compare API fast-path (`files.length < 300 && total_commits < 250`) + pre-scan raw tarball SHA-256 fallback, sanitized PR-body & blocked-issue finding rendering, and exported non-mutating `checkProviderUpdates` / `checkSingleProviderUpdate` DI seams.

### Legal

**Status:** reviewed (CLO Rule interface, 2026-12-14)
**Assessment:** CLO issued binding rulings 0–7 (persisted in `decision-challenges.md` as `operator (legal-risk)`): exact verbatim replacement wording for all 3 canonical legal docs (`privacy-policy` §4.1/§10, `gdpr-policy` §2.1/§6 ¶1/§6 "Other services", `data-protection-disclosure` §3.1(e)/§4.3/§9.1(b)) and all 3 Eleventy mirrors (+ mirror hero `<p>` date bump to `December 14, 2026`), confirmed no `TC_VERSION` bump (`2.6.2`), no new sub-processor, and no new Article 30 Processing Activity, drafted merge-conditioned `compliance-posture.md` correction & supersession comments + `LCA-2` replacements, and set 5 binding governance conditions (F1–F5) for `foreign_license_marker` narrow clearance (whose stricter F1 non-allowlistable set supersedes CTO T1.4(5)'s wider frontmatter-license arm).

### Product (CPO Plan-Time Sign-Off)

**Status:** reviewed — **APPROVED** (`soleur:product:cpo`, 2026-12-14, for `brand_survival_threshold: single-user incident`, `requires_cpo_signoff: true`)
**Assessment:** Confirmed `single-user incident` threshold is well-calibrated (a fail-open allowlist/multi-hit bug could expose a founder's code or cloud credentials, and 21-day staleness refresh prevents avoidable stale banners on quiet packs). Confirmed CLO Part D legal copy aligns cleanly with `brand-guide.md` and `constitution.md` (zero banned claims, honest first-use agent invocation language, clear separation of local CLI egress vs Hosted Concierge zero runtime egress). Confirmed `UI-surface tier: NONE` and clean `#14151` closure. Watchpoints for implementation/PR review: keep `segment-b-positioning-guard.test.ts` and `legal-doc-consistency.test.ts` green, and ensure `soleur:engineering:review:user-impact-reviewer` runs at PR review time.

## Deepen-Plan Verification Summary (2026-12-14)

- **Mechanical gates passed:** `python3 scripts/lint-guard-contract.py` (3 guards, 100% pass), `python3 scripts/lint-infra-no-human-steps.py` (0 violations), `deepen-plan §4.8` PAT grep (`PAT_GREP_CLEAN`), and `probe-verb-gate.sh` (`bash scripts/probe-provider-skills.sh` -> pass).
- **Verify-the-Negative pass (§4.45):** Verified 10/10 negative security & legal claims against worktree code (`sync-providers.mjs`, `Dockerfile`, `SKILL.md`, `manifest.yaml`, `segment-b-positioning-guard.test.ts`, `legal-doc-consistency.test.ts`, `lint-legal-scope-block-placement.sh`, `lint-shell-capture-exit.baseline.txt`, `nfr-register.md`). Caught and fixed 1 contradiction (`check-telemetry-surface.sh:115` baseline variable name `match` in `scripts/lint-shell-capture-exit.baseline.txt:128`).
- **Mechanical SpecFlow + Plan Review fixes folded into plan:**
  1. `findAllForeignLicenseMarkers` / `findForeignFrontmatterLicense`: mark single-line hex-escaped keys (`!LICENSE_TOKEN_RE.test(line) || normTokens > rawTokens`) as `allowlistable: false` (CLO F1 item 5); accumulate `accounted` / `accountedTokens` across all `hasLicenseToken(line)` lines + incremental `extraSeen` in the split-key loop; project `{ line, detail }` in backward-compatible `findForeignLicenseMarker` wrapper.
  2. `extractFindings`: parse `stdout.split("\n")` line-by-line (stripping trailing `\r`) so CRLF and `U+2028`/`U+2029` never truncate snippets or corrupt `line 0` hashes.
  3. `scanHydratedPack`: catch `scanner_line_out_of_bounds` inside `worker()` so `Promise.all` attaches `err.scanSummary`; clarify file-count vs finding-count semantics; unify `unpinnedReviewFindings` + `reviewReportEntries`; normalize `blocked[].findings` cleanly.
  4. `hydrateProvider` & `checkSingleProviderUpdate`: return `verifyTriggeredAllowKeys` on both cached and fresh paths; pass `parsedEntries` in Branch 1 staleness refresh (no double download); use injected `nowDate` for `today`/`checked_at`; tighten `previous_filename == null || (...)`; keep scanner entries by `existsSync` when `!opts.scan`.
  5. `.github/workflows/scheduled-provider-skills-sync.yml`: guard single-provider merge on `prevLock.schema_version === nextLock.schema_version`; sanitize `.path`, `.rule_id`, and `.snippet` in `jq`; scope PR-body `### New / Unpinned REVIEW Findings` to `.updated[]`; preserve single `reason="$(printf` line.
  6. `plugins/soleur/test/provider-skills.test.ts`: enumerated all existing test migration sites (`:1198`, `:1728`, `:2015`, `:2227-2280`, `:2349-2435`, `:2875`, `:3098`).

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`unit` — Scanner exact 1-based line numbers (`skill-security-scan.test.ts`):**
   - Given a markdown file with 2 fenced code blocks before a `new Function(...)` block, when `check-codeexec.sh` runs, then the emitted `line` equals the exact 1-based line number in the source file.
   - Given a markdown file with a 5-line YAML frontmatter block containing `jailbreak` on line 3 and a body `REVIEW` match on line 12, when `check-prompt-injection.sh` runs, then `mode-jailbreak-fm` reports `line: 3` and the body rule reports `line: 12` (and the `±3` proximity window does not leak from frontmatter into body).
   - Given a markdown file with `fetch("https://api.example.com/data")` on line 7, when `check-telemetry-surface.sh` runs, then `outbound-beacon` reports `line: 7` (not `0`).
2. **`unit` — Lockfile v2 schema & CLO F3 validation (`provider-skills.test.ts`):**
   - Given `schema_version: 1`, legacy `content_sha256`/`rule_ids`, duplicate `(path, rule_id, line_sha256)`, `rule_id: "check-failed"`, unknown `tripwire:fake:id`, or a `foreign_license_marker` entry missing either a dated CLO note or `ADR-347`, when `validateLockfile` runs, then it throws `lockfile_invalid: ...`.
3. **`unit` — Rule + matched-line allowlist & line-shift tolerance (`provider-skills.test.ts`):**
   - Given a hydrated `.md` file with an allowlisted `HIGH-RISK` line and 10 new lines inserted above it (unrelated upstream edit), when `scanHydratedPack` runs, then the pack PASSES with `allowlisted === 1`.
   - Given a 1-byte edit to that matched line (including appending a payload past column 200), when `scanHydratedPack` runs, then it FAILS with `scan_failed` (`high_risk_verdict`).
   - Given a `HIGH-RISK` verdict with 0 parsed finding bullets or `line 999` out of bounds, when `scanHydratedPack` runs, then it FAILS closed (`high_risk_unparsed_findings` / `scanner_line_out_of_bounds`).
4. **`unit` — Post-strip tripwires & `foreign_license_marker` multi-hit completeness (`provider-skills.test.ts`):**
   - Given a hydrated file with two `GOOGLE_ISSUE_TRACKER_URL_RE` hits where only hit #1 is pinned via `tripwire:google-reporting-issues-sections:issue-tracker-url`, when `verifyHydratedPack` runs, then hit #2 FAILS with `strip_failed` (no first-hit shadowing); when both are pinned, `verifyHydratedPack` PASSES and returns both keys in `triggeredAllowKeys`.
   - Given a hydrated file with two `Business Source License marker` lines where only hit #1 is pinned via `foreign_license_marker` (with valid CLO+ADR-347 `reason`), when `verifyHydratedPack` runs, then hit #2 FAILS with `foreign_license_marker`; when both are pinned, it PASSES.
   - Given a hydrated file with `frontmatter does not parse` or canonical `license: GPL-3.0` or duplicate `license:` or continued `license:` or split-key frontmatter token, even with a matching `(path, "foreign_license_marker", line_sha256)` entry, when `verifyHydratedPack` runs, then it FAILS closed (CLO Condition F1).
   - Given a modified `verify_allowlist` pin, when `computeProviderConfigSha256` runs, then the digest changes (invalidating `.hydrated.json` cache); editing only `reason` or scanner-only pins keeps `config_sha256` stable.
5. **`unit` — Optional `REVIEW` pinning & snippet sanitization (`provider-skills.test.ts`):**
   - Given a file with two `REVIEW` findings where one is pinned in `scan_allowlist` and one is unpinned, when `scanHydratedPack` runs, then `failures` is empty, `reviewPinned === 1`, `reviewUnpinned === 1`, `unpinnedReviewFindings` contains only the unpinned finding with sanitized snippet (newlines/bidi/controls/backticks stripped, `<= 120` chars).
6. **`unit` — `checkSingleProviderUpdate` & `checkProviderUpdates` scoped diff + staleness refresh (`provider-skills.test.ts`):**
   - Given `headSha !== commit_sha`, `daysStale === 5`, and Compare API returning `< 300` files & `< 250` commits with 0 in-scope paths (`filename` and `previous_filename` both out of scope), when `checkSingleProviderUpdate` runs, then it returns `status: "unchanged"`, `reason: "no_scoped_diff"` without downloading either tarball.
   - Given Compare API returning `files.length === 300` (truncated) or omitting `files`, when `checkSingleProviderUpdate` runs, then it downloads both tarballs and computes exact `added_count`, `modified_count`, and `removed_count` by raw SHA-256 before scanning; if all three are `0` and `daysStale < 21`, it returns `unchanged` without invoking the scanner.
   - Given 2 in-scope `.md` files edited in place (`+0 / ~2 / -0`), when `checkSingleProviderUpdate` runs, then it returns `status: "updated"`, `modified_count: 2`, `refresh_reason: "content_changed"`.
   - Given `daysStale === 21` and `headSha === commit_sha` (OR `headSha !== commit_sha` with 0 scoped diff), when `checkSingleProviderUpdate` runs, then it verifies+scans and returns `status: "updated"`, `refresh_reason: "staleness_refresh"`, refreshing `last_verified` to `today`.
   - Given a stale allowlist entry whose line no longer triggers on the candidate commit, when `checkSingleProviderUpdate` runs with `--scan`, then it prunes that tuple into `pruned_allowlist` while keeping triggered tuples intact.
7. **`integration` — Committed lockfile, live verify, workflow & legal gates:**
   - `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8` passes 6/6 (`high_risk=0`, 0 `foreign_license_marker` pins).
   - `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`.
   - `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, `bun test apps/web-platform/test/legal-doc-consistency.test.ts apps/web-platform/test/legal-doc-shas-guard.test.ts`, and `bash scripts/lint-bot-synthetic-completeness.sh` all exit `0`.

## Dependencies & Risks

- **Live tarball download during Phase 2 lockfile migration:** Requires outbound HTTPS to `github.com` / `codeload.github.com` during implementation Phase 2 to compute exact v2 `line_sha256` hashes for the 50 existing allowlist entries (unit tests remain 100% network-sealed).
- **Eleventy build & `segment-b-positioning-guard`:** Editing `plugins/soleur/docs/pages/legal/*` triggers Eleventy builds and Segment-B lexical checks on all built `/legal/` pages; verified CLO wording avoids all banned terms (`secures`, `GDPR-compliant`, `fully-autonomous`, `24/7`, `Company-as-a-Service`).
- **Existing workflow parser test (`provider-skills.test.ts:2726-2765`):** Editing `.github/workflows/scheduled-provider-skills-sync.yml` must preserve the `case "$reason" in` license arm and the single `reason="$(printf '%s' "$raw_reason" | tr ... | cut -c1-160)"` sanitizer line verbatim.

## References & Research

- Issues: `#14066`, `#14094`, `#14067`, `#14151`
- Precedent PRs: `#13310` (`be2f9ce076`), `#14051`, `#14060`, `#14083`, `#14117` (`81a5ad0f35`), `#14166`
- Architecture: `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md`
- Decision record: `knowledge-base/project/specs/feat-one-shot-provider-skills-14066-14094-14067/decision-challenges.md`
