# Tasks — feat-one-shot-google-microsoft-providers-pack

Plan: `knowledge-base/project/plans/2026-12-13-feat-onboard-google-microsoft-provider-packs-plan.md`

## 1. Setup

- [ ] 1.1 Load `soleur:typescript-node` (stack skill) before editing `plugins/soleur/scripts/sync-providers.mjs`.
- [ ] 1.2 Re-verify the pins with a Class R read in an empty scratch directory:
  - archive sha256 `86457762…afa0a` at `b1e44180e3f334c1df0124e1eefdba3dc6508ffd`;
  - LICENSE sha256 `cfc7749b…3d30`;
  - no root NOTICE;
  - exactly 3 files carry an exact-title Reporting Issues heading, all under `skills/cloud/`, found with the exact grep from plan Phase 1.3 (not a prefix grep); 0 setext variants and 0 CRLF files.
- [ ] 1.3 Apply `## Scan Baseline` (CTO ruling 9):
  - add three `exclude_globs`: `skills/cloud/developing-genkit-go/**`, `skills/cloud/developing-genkit-dart/**`, `skills/cloud/agent-platform-migrate-from-ai-studio/**`;
  - take the six net false-positive allowlist candidates;
  - re-confirm that no in-scope skill links into the excluded directories.

## 2. Core Implementation

- [ ] 2.1 Write the Guard 1 tests in `plugins/soleur/test/provider-skills.test.ts` first: rows 1–8, synthetic fixtures only. Row 2 calls `verifyHydratedPack` directly with `expect(() => …).toThrow(/strip_failed/)`. Confirm each RED row is red, then run the manual harness mutations H1/H2 once and record them in the PR body.
- [ ] 2.2 Implement the strip rule in `plugins/soleur/scripts/sync-providers.mjs`:
  - 2.2.1 export `GOOGLE_REPORTING_ISSUES_RULE` and `REPORTING_ISSUES_TITLE_RE = /^Reporting Issues$/i` (no g/y flag), and build `ALLOWED_STRIP_RULES` from the rule constant (CTO ruling 10; no registry);
  - 2.2.2 export `stripHeadingSections(content, titleRe)` with JSDoc: fence-aware, CR-stripped lexing that pushes raw bytes, a `{0,3}`-indent heading regex with closing-`#` handling, ATX only, no line-level drops, no whitespace normalisation, `modified` from a match flag;
  - 2.2.3 add the `scrubProviderFile` branch guarded on the constant, calling `insertModHeader` only when `modified` is true;
  - 2.2.4 in `verifyHydratedPack`, behind the same guard, require `stripHeadingSections(text, REPORTING_ISSUES_TITLE_RE).modified === false`, failing with `strip_failed`;
  - 2.2.5 add the new exports to the test file's import list.
- [ ] 2.3 Make `bun test plugins/soleur/test/provider-skills.test.ts` green.
- [ ] 2.4 Append the `google-cloud` lock entry to `plugins/soleur/providers.lock.json`, using the pinned SHA and hashes, `include_globs: ["skills/cloud/**/*.md"]`, the strip rule, `entry_skill: null`, and `exclude_globs` from 1.3.
- [ ] 2.5 Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider google-cloud --dest "$(mktemp -d)" --scan --jobs 8`. Audit each HIGH-RISK finding into `scan_allowlist`, taking `content_sha256` from the hydrated `.hydrated.json` `file_sha256s` and using exact `rule_ids`. Expect `files=1125` with the six allowlisted entries and 0 un-allowlisted HIGH-RISK. Re-run until it exits 0.
- [ ] 2.6 Run `verify --provider google-cloud --scan` and confirm `SOLEUR_PROVIDER_VERIFY_OK` with `files=1125` and `modified=3`.
- [ ] 2.7 Run `check-updates --provider google-cloud --scan --report-json <f>` and confirm `.blocked | length == 0`. Do NOT pass `--write-lock`.
- [ ] 2.8 Run a full-lock `verify --scan --jobs 8` and confirm all 3 providers are green.
- [ ] 2.9 In `plugins/soleur/skills/provider-skills/SKILL.md`, update the notice (Google LLC), the table row, Step 1 (ID, config hints, and the hosted all-packs listing pattern changed to `*@*/.hydrated.json`) and Step 3 (a keyword-narrowing bullet: never list every Google skill). Leave `description:` unchanged.
- [ ] 2.10 Add the google/skills block to `plugins/soleur/NOTICE`, with no Copyright line.
- [ ] 2.11 In `knowledge-base/legal/compliance-posture.md`, update `last_updated`, add the dated header comment, add the `google-cloud` row, and add the Microsoft scope-out line (#14084).
- [ ] 2.12 In `plugins/soleur/README.md`, update the `provider-skills` row: Google Cloud in the vendor list and in the non-endorsement clause.
- [ ] 2.13 In `scripts/probe-provider-skills.sh`, require `google-cloud` and update the error message.
- [ ] 2.14 Add `## Amendment 2026-12-13: provider admission criteria` to ADR-347, items 1–5 (including the three excluded directories, the re-audit runbook and the reviewer recipe).
- [ ] 2.15 File one follow-up issue (milestone "Post-MVP / Later") to change `scan_allowlist` from a whole-file `content_sha256` pin to a pin on the rule plus the matched line (CTO F1).

## 3. Testing and Verification

- [ ] 3.1 `bun test plugins/soleur/test/provider-skills.test.ts`
- [ ] 3.2 `bun test plugins/soleur/test/components.test.ts`, with the budget unchanged
- [ ] 3.3 `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` prints `cursor-name-map ok`
- [ ] 3.4 `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`; also run the Guard 2 negative rows against temp locks
- [ ] 3.5 `bash plugins/soleur/test/c4-count-parity.test.sh`
- [ ] 3.6 `cd apps/web-platform && npx vitest run test/provider-skills-sandbox.test.ts`
- [ ] 3.7 Run the AC12 merge-base diff check (no LICENSE, docs/legal, components.test.ts, Dockerfile or sync workflow edits)
- [ ] 3.8 PR body: `Ref #14084`, a `## Changelog` section, the `semver:minor` label, and a note to measure the Concierge image delta in CI
