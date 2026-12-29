# Tasks: `feat-one-shot-provider-skills-14066-14094-14067`

Plan: `knowledge-base/project/plans/2026-12-14-feat-provider-skills-sync-diff-rule-line-pins-legal-egress-plan.md`
Issues: `#14066`, `#14094`, `#14067`, `#14151` | PR: `#14183`

## Phase 1: Scanner Line-Number Fixes & `sync-providers.mjs` Engine Refactor (#14066, #14094)

- [x] **1.1** Fix exact 1-based line-number preservation in `plugins/soleur/skills/skill-security-scan/scripts/check-codeexec.sh` (`if (in_block) { in_block=0; print ""; next }`), `plugins/soleur/skills/skill-security-scan/scripts/check-prompt-injection.sh` (pad inactive file + delimiters with `print ""`), and `plugins/soleur/skills/skill-security-scan/scripts/check-telemetry-surface.sh` (`while IFS=':' read -r line match; do` + `[ -z "$line" ] && continue` — keeping variable name `match` verbatim for `scripts/lint-shell-capture-exit.baseline.txt:128` — and emit `"$line"` instead of `"0"`).
- [x] **1.2** Add exact 1-based line-number regression tests for all 3 scanner scripts (including multi-fence blocks, frontmatter+body isolation, and URLs with multiple `:`) in `plugins/soleur/test/skill-security-scan.test.ts` and verify `bun test plugins/soleur/test/skill-security-scan.test.ts` passes.
- [x] **1.3** Upgrade `plugins/soleur/scripts/sync-providers.mjs` lockfile validation and hashing:
  - [x] **1.3.1** Require `schema_version === 2` in `validateLockfile`; replace `ALLOWLIST_ALLOWED_KEYS` with `Set(["path", "rule_id", "line_sha256", "reason"])` (rejecting legacy `content_sha256`/`rule_ids`), enforce composite uniqueness `(path, rule_id, line_sha256)`, reject `rule_id === "check-failed"`, validate `tripwire:*` against derived `ALLOWED_TRIPWIRE_RULE_IDS`, and enforce CLO Condition F3 (`/\bCLO\b/i` + `/\b20\d{2}-\d{2}-\d{2}\b/` + `/\bADR-347\b/`) on `foreign_license_marker` entries.
  - [x] **1.3.2** Include sorted `verify_allowlist` tuples (`tripwire:*` and `foreign_license_marker`, omitting `reason`) in `computeProviderConfigSha256`.
  - [x] **1.3.3** Export `hashRawLine`, `hashLineSpan`, `computeFindingLineSha256` (fail-closed `scanner_line_out_of_bounds`, `line0:<snippet>` for `line === 0`), `sanitizeFindingSnippet`, and line-by-line `extractFindings` (CRLF/`U+2028`-safe).
- [x] **1.4** Upgrade `scanHydratedPack`, `verifyHydratedPack`, and `hydrateProvider` in `plugins/soleur/scripts/sync-providers.mjs`:
  - [x] **1.4.1** Update `scanHydratedPack` to per-finding `(path, rule_id, line_sha256)` enforcement (catching `scanner_line_out_of_bounds` inside `worker()`, failing closed on 0 parsed `HIGH-RISK` findings, preserving per-file vs per-finding counts, separating `unpinnedReviewFindings` vs `allowlistedFindings`, updating exported `reviewReportEntries`).
  - [x] **1.4.2** Add `id` to every `HEADING_STRIP_RULES` tripwire (`reporting-heading`, `issue-tracker-url`, `feedback-url`) and update `verifyHydratedPack` to global `matchAll` multi-hit evaluation (attaching `err.finding` on un-allowlisted hits).
  - [x] **1.4.3** Refactor `findForeignLicenseMarker` -> `findAllForeignLicenseMarkers` (multi-hit across frontmatter + body, `accounted`/`accountedTokens` + incremental `extraSeen` split-key tracking, CLO F1 strict `allowlistable` flag marking single-line hex-escaped keys and all 5 disallowed classes `allowlistable: false`; project `{ line, detail }` in `findForeignLicenseMarker` wrapper) and return `triggeredAllowKeys` from `verifyHydratedPack` and `verifyTriggeredAllowKeys` from BOTH `hydrateProvider` return paths.
- [x] **1.5** Extract `STALENESS_REFRESH_DAYS = 21`, `isProviderKeptPath`, `verifyArchiveLicenseAndNotice`, `checkSingleProviderUpdate`, and `checkProviderUpdates` (non-mutating, `{ fetchImpl, scanScriptPath, nowDate }`, using `nowDate` for `today`/`checked_at`):
  - [x] **1.5.1** Implement Branch 1 (`headSha === p.commit_sha` + `daysStale >= 21` -> refresh with `parsedEntries`, `refresh_reason: "staleness_refresh"`, `from_sha === to_sha`, `+0/~0/-0`).
  - [x] **1.5.2** Implement Branch 2 Compare API fast-path (`!needsStalenessRefresh`, `ahead|identical`, `files.length < 300`, `total_commits < 250`, checking `filename` AND `previous_filename == null || ...`) + pre-scan raw tarball SHA-256 diff (`added_count`, `modified_count`, `removed_count`) + union allowlist pruning (preserving scanner entries by `existsSync` when `!opts.scan`) + normalized `blocked[].findings` (capped 50) + `report.json` `schema_version: 2` + updated `SOLEUR_PROVIDER_REVIEW` stdout line.

## Phase 2: Lockfile v2 Migration, Live Verify, Workflow Update, & ADR-347 Amendment (#14066, #14094)

- [x] **2.1** Hydrate all 6 pinned packs into a temporary directory, migrate all 50 existing `scan_allowlist` entries in `plugins/soleur/providers.lock.json` (`schema_version: 2`) to exact flat `{ path, rule_id, line_sha256, reason }` tuples (0 `foreign_license_marker` entries per CLO F4), and verify live `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8` passes 6/6 (`high_risk=0`).
- [x] **2.2** Update `.github/workflows/scheduled-provider-skills-sync.yml`:
  - [x] **2.2.1** Guard single-provider merge (`open-pr`) with `if (prevLock.schema_version === nextLock.schema_version)`.
  - [x] **2.2.2** Update `open-pr` PR summary (`+<added> / ~<modified> / -<removed>`, `[<refresh_reason>]`, new/pinned REVIEW counts) and add sanitized `### New / Unpinned REVIEW Findings` section (PR-scoped `.updated[]`, capped 25/provider & 60 total, `_None._` when empty, re-sanitizing `.path`, `.rule_id`, `.snippet` in `jq`).
  - [x] **2.2.3** Append up to 10 sanitized matched findings in `check` blocked alert issue body while preserving `case "$reason" in` and the single `reason="$(printf ...)"` line verbatim.
- [x] **2.3** Re-pin `.github/workflows/scheduled-provider-skills-sync.yml`'s exact SHA-256 in `scripts/lint-bot-synthetic-completeness.sh` (line 129).
- [x] **2.4** Append `## Amendment 2026-12-14 (5)` to `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` covering `schema_version: 2`, CLO F1–F4 `foreign_license_marker` clearance, tripwire pins, optional REVIEW pinning, scoped diff + 21-day staleness refresh, and `#14067` CLI egress disclosure cross-reference.

## Phase 3: Legal Disclosures, Mirrors, `LEGAL_DOC_SHAS`, `compliance-posture.md`, & `LCA-2` (#14067)

- [x] **3.1** Apply CLO Ruling 1 verbatim to `docs/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/privacy-policy.md` (`**Last Updated:**`, mirror hero `<p>` `December 14, 2026`, §4.1, §10).
- [x] **3.2** Apply CLO Ruling 2 verbatim to `docs/legal/gdpr-policy.md` and `plugins/soleur/docs/pages/legal/gdpr-policy.md` (`**Last Updated:**`, mirror hero `<p>` `December 14, 2026`, §2.1, §6 ¶1, §6 "Other services").
- [x] **3.3** Apply CLO Ruling 3 verbatim to `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (`**Last Updated:**`, mirror hero `<p>` `December 14, 2026`, §3.1(e), §4.3 table, §9.1(b)).
- [x] **3.4** Recompute SHA-256s of the 3 edited canonical docs and update `LEGAL_DOC_SHAS` in `apps/web-platform/lib/legal/legal-doc-shas.ts` (`TC_VERSION` stays `2.6.2`).
- [x] **3.5** Apply CLO Ruling 5 to `knowledge-base/legal/compliance-posture.md` (top-of-file merge-conditioned dated correction comment, inline Ref #14051 supersession marker, and `2026-12-14` dates on the 3 rows in `## Legal Documents`).
- [x] **3.6** Apply CLO Ruling 6 (`LCA-2`) to `plugins/soleur/NOTICE` (remove `25 markdown skills` / `29 markdown skills`) and `plugins/soleur/skills/provider-skills/SKILL.md` (remove `(25 skills)` / `(29 skills)` from Supported Providers table; leave `description:` and `ITEM7_LEAD` `16 at the pin` untouched).

## Phase 4: Tests & Full Guard Verification

- [x] **4.1** Update existing v1-shaped fixtures/assertions in `plugins/soleur/test/provider-skills.test.ts` (`ProviderScanAllowlistEntry`, inline `schema_version: 1` locks, `Guard 2` probe negative control, `HEADING_STRIP_RULES` `Object.keys` at `:2015`, `review-stub.sh`/`cuStub` multi-line padding, `reviewReportEntries`/`SOLEUR_PROVIDER_REVIEW`/`prevArchive404`, and committed-lock `azure`/`terraform`/`vercel` assertions) and add full unit + integration coverage for Guard 1, Guard 2, and Guard 3 (including CLO F1–F4 mutation rows).
- [x] **4.2** Run affected unit/integration/guard gates locally:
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
  - Verify CI's required `test`, `critical-css-gate`, and `lint-bot-statuses` checks pass on the pushed head.
