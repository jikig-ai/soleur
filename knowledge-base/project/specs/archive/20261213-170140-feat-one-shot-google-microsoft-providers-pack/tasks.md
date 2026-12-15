# Tasks — feat-one-shot-google-microsoft-providers-pack

Plan: `knowledge-base/project/plans/2026-12-13-feat-onboard-google-microsoft-provider-packs-plan.md`

## 1. Setup

- [x] 1.1 Load `soleur:typescript-node` (stack skill) before editing `plugins/soleur/scripts/sync-providers.mjs`.
- [x] 1.2 Re-verify the pins with a Class R read in an empty scratch directory:
  - `gh api repos/google/skills/compare/b1e44180e3f334c1df0124e1eefdba3dc6508ffd...main --jq .status` prints `identical` or `ahead`;
  - archive sha256 `86457762…afa0a` at `b1e44180e3f334c1df0124e1eefdba3dc6508ffd`;
  - LICENSE sha256 `cfc7749b…3d30`;
  - no root NOTICE;
  - exactly 3 files carry an exact-title Reporting Issues heading (levels 1–6, `Reporting[[:space:]]+Issues`), all under `skills/cloud/`, 2 of them in scope after the exclusions; found with the exact grep from plan Phase 1.3 (not a prefix grep); 0 setext variants and 0 CRLF files;
  - the Google-org issue URLs (2 at plan time) sit only inside those 2 sections;
  - record the remaining in-scope agent-environment directives (plan Phase 1.4 grep).
- [x] 1.3 Apply `## Scan Baseline` (CTO rulings 9 and 11):
  - add five `exclude_globs`: `skills/cloud/developing-genkit-go/**`, `skills/cloud/developing-genkit-dart/**`, `skills/cloud/agent-platform-migrate-from-ai-studio/**`, `skills/cloud/firebase-basics/**`, `skills/cloud/google-agents-cli-onboarding/**`;
  - take the six net false-positive allowlist candidates;
  - re-confirm that no in-scope skill links into the excluded directories.

## 2. Core Implementation

- [x] 2.1 Write the tests in `plugins/soleur/test/provider-skills.test.ts` first, synthetic fixtures only, every `hydrateProvider` call with `tarGzBuffer`:
  - Guard 1 rows 1–12 as `test.each` cases, with full-message assertions (`strip_failed: google-reporting-issues-sections section survived in …` and `… issue-tracker URL survived in …`), plus the idempotency loop;
  - Guard 2 rows 1–3 and the positive control, via `spawnSync` with `PROVIDER_SKILLS_PROBE_LOCK`;
  - the test pinning the two Step 3.4 router sentences.
  Confirm they are red before the implementation exists.
- [x] 2.2 Implement the strip rule in `plugins/soleur/scripts/sync-providers.mjs`:
  - 2.2.1 export `GOOGLE_REPORTING_ISSUES_RULE`, `REPORTING_ISSUES_TITLE_RE = /^Reporting\s+Issues$/i` and `GOOGLE_ISSUE_TRACKER_URL_RE` (no g/y flag), and build `ALLOWED_STRIP_RULES` from the rule constant (CTO ruling 10; no registry);
  - 2.2.2 export `stripHeadingSections(content, titleRe)` with JSDoc: frontmatter copied through unlexed; CR-stripped lexing that pushes raw bytes; heading levels 1–6 with `{0,3}` indent and closing-`#` handling; CommonMark fence rules, with fence tracking that continues inside a dropped section; ATX only; no line-level drops; no whitespace normalisation; `modified` from a match flag; EOF semantics as pinned by Guard 1 row 5d;
  - 2.2.3 add the `scrubProviderFile` branch guarded on the constant, calling `insertModHeader` only when `modified` is true;
  - 2.2.4 in `verifyHydratedPack`, behind the same guard, require `stripHeadingSections(text, REPORTING_ISSUES_TITLE_RE).modified === false` and no `GOOGLE_ISSUE_TRACKER_URL_RE` match anywhere (fences included), each with its full `strip_failed` message;
  - 2.2.5 add the new exports to the test file's import list.
- [x] 2.3 Make `bun test plugins/soleur/test/provider-skills.test.ts` green. Then record, per RED row and for H1/H2, a sandbox mutation run (`scripts/soleur-sandbox.sh new test-design`): pristine control exit 0, mutant exit 1 naming that row's test, and a diff showing the edit landed in the new code (AC6).
- [x] 2.4 Append the `google-cloud` lock entry to `plugins/soleur/providers.lock.json`, using the pinned SHA and hashes, `include_globs: ["skills/cloud/**/*.md"]`, the strip rule, `entry_skill: null`, and `exclude_globs` from 1.3.
- [x] 2.5 Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider google-cloud --dest "$(mktemp -d)" --scan --jobs 8`. Audit each HIGH-RISK finding into `scan_allowlist`, taking `content_sha256` from the hydrated `.hydrated.json` `file_sha256s` and using exact `rule_ids`. Expect `files=1102` with the six allowlisted entries and 0 un-allowlisted HIGH-RISK. Re-run until it exits 0. Audit REVIEW verdicts against the Scan Baseline list and record them in the PR body (AC16).
- [x] 2.6 Run `verify --provider google-cloud --scan` and confirm `SOLEUR_PROVIDER_VERIFY_OK` with `files=1102` and `modified=2`.
- [x] 2.7 Run `check-updates --provider google-cloud --scan --report-json <f>`. Confirm `.blocked | length == 0`, or, if upstream HEAD moved past the pin, list each blocked entry in the PR body as upstream drift. Do NOT pass `--write-lock`.
- [x] 2.8 Run a full-lock `verify --scan --jobs 8` and confirm all 3 providers are green.
- [x] 2.9 In `plugins/soleur/skills/provider-skills/SKILL.md`:
  - update the notice (Google LLC) and add the table row;
  - Step 1: add the ID and config hints, and change the hosted all-packs listing pattern to `*@*/.hydrated.json`;
  - Step 3: add the keyword-narrowing bullet (never list every Google skill), replacing item 1's `**/SKILL.md` example;
  - Step 3.4: add the agent-environment bullet (CTO ruling 11, CLO ruling L3), including the note that `npx skills add google/skills` companions are already in the pack, and the usage-attribution default-off bullet (CTO ruling 12, CLO ruling L1).
  Leave `description:` unchanged.
- [x] 2.10 Add the google/skills block to `plugins/soleur/NOTICE`, with no Copyright line, naming both exclusion classes.
- [x] 2.11 In `knowledge-base/legal/compliance-posture.md`, update `last_updated`, add the dated header comment, add the `google-cloud` row, and add the Microsoft scope-out line (#14084). The row and the comment name the five exclusions by class and the router-mediated, not-stripped, usage-attribution posture (CLO ruling L1(b)).
- [x] 2.12 In `plugins/soleur/README.md`, update the `provider-skills` row: Google Cloud in the vendor list and in the non-endorsement clause.
- [x] 2.13 In `scripts/probe-provider-skills.sh`, require `google-cloud`, update the error message, and add `LOCK_FILE="${PROVIDER_SKILLS_PROBE_LOCK:-…}"`.
- [x] 2.14 Add `## Amendment 2026-12-13: provider admission criteria` to ADR-347, items 1–6. These cover the agent-environment admission criterion, the five excluded directories, the usage-attribution posture, the tripwire, the tripwire-hit rule, the re-audit runbook and the reviewer recipe.
- [x] 2.15 (#14094) File one follow-up issue (milestone "Post-MVP / Later") to change `scan_allowlist` from a whole-file `content_sha256` pin to a pin on the rule plus the matched line (CTO F1).

## 3. Testing and Verification

- [x] 3.1 `bun test plugins/soleur/test/provider-skills.test.ts`
- [x] 3.2 `bun test plugins/soleur/test/components.test.ts`, with the budget unchanged
- [x] 3.3 `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` prints `cursor-name-map ok`
- [x] 3.4 `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`
- [x] 3.5 `bash plugins/soleur/test/c4-count-parity.test.sh`
- [x] 3.6 `cd apps/web-platform && npx vitest run test/provider-skills-sandbox.test.ts`
- [x] 3.7 Run the AC12 merge-base diff check (no LICENSE, docs/legal, components.test.ts, Dockerfile or sync workflow edits)
- [x] 3.8 Read this PR's `quality-advisory` run duration and record it; raise the umbrella `timeout-minutes` to 40 in `.github/workflows/pr-quality-guards.yml` only if it exceeds 15 minutes (CTO ruling 14, AC17)
- [x] 3.9 PR body: `Ref #14084`, a `## Changelog` section, the `semver:minor` label, a note to measure the Concierge image delta in CI, the sandbox mutation records (AC6) and the REVIEW audit (AC16)
