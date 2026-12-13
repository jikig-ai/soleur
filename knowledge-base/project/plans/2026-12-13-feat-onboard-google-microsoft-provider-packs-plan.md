---
title: "feat(provider-skills): onboard google/skills as the google-cloud provider pack (MicrosoftDocs/agent-skills evaluated and scoped out)"
type: feat
date: 2026-12-13
slug: feat-onboard-google-microsoft-provider-packs
branch: feat-one-shot-google-microsoft-providers-pack
issue: 14083
closes: none
priority: p2-medium
domain: engineering, legal
brand_survival_threshold: aggregate pattern
lane: cross-domain  # fail-closed default: no spec.md lane for this branch
---

# feat(provider-skills): onboard google/skills as `google-cloud`; scope out MicrosoftDocs/agent-skills

## Overview

This change adds the next upstream skill pack to the ADR-347 out-of-git provider lockfile, `plugins/soleur/providers.lock.json`. It copies the file set of the Cloudflare + AWS Core onboarding (PR #14051) and of the AWS Core lockfile bump (PR #14060, released as v3.437.1). The operator asked for two upstreams to be evaluated against the ADR's admission criteria: a permissive SPDX license allowlist, self-contained markdown reference structure, and redistributability.

- **`google/skills` passes and is admitted** as provider id `google-cloud`, scoped to `skills/cloud/**/*.md`. That is 205 skills and 1,125 markdown files (10.7 MB raw over all of `skills/cloud`, about 10.35 MB after the exclusions), after excluding three skill directories whose upstream text pipes a remote installer to a shell (CTO ruling 9). It is pinned at commit `b1e44180e3f334c1df0124e1eefdba3dc6508ffd`.
- **`MicrosoftDocs/agent-skills` fails and is scoped out** with reasons recorded. It fails on license: CC-BY-4.0 content plus MIT `LICENSE-CODE`, and CC-BY-4.0 is not in `ALLOWED_LICENSES`. It also fails on structure: it is a live-fetch URL index that requires network access, which the hosted Concierge does not allow. A CTO ruling and a CLO ruling cover this. Tracking issue: #14084.

One small code change rides along. Three Google cloud skills carry an upstream `## Reporting Issues` section pointing at public GitHub issue trackers. ADR-347 already removes vendor feedback-filing directives with a deterministic rule, so this change adds one more strip rule, `google-reporting-issues-sections`, with a rule-scoped post-strip verifier. This keeps the tier's posture claim true ("feedback-filing directives deterministically stripped").

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified) | Plan response |
|---|---|---|
| "Follow the same pattern as the aws-core provider onboarding and lockfile bump merged 2026-12 (v3.437.1)" | v3.437.1 is PR #14060 (`gh release view v3.437.1`). It touched only `providers.lock.json` and `compliance-posture.md`. The *onboarding* file set comes from PR #14051, which also touched `NOTICE`, both `LICENSE` files, `README.md`, `provider-skills/SKILL.md` and the probe script. | Mirror #14051's **per-provider** legal and docs surfaces: NOTICE, compliance-posture row, SKILL.md table and notice, README row, probe. Do not touch #14051's one-time infrastructure (Dockerfile, workflow, sandbox, the hydrator core). |
| "compliance-posture / docs/legal third-party disclosures and Eleventy mirrors the ADR requires for a new provider" | ADR-347 and the #14051 CLO ruling require **no** `docs/legal/*` or Eleventy legal-mirror change. No `docs/legal/**` or `plugins/soleur/docs/**` page names provider packs (repo-research sweep). Hydration hosts are unchanged (github.com, codeload.github.com). | The CLO ruled that `docs/legal/*` and the mirrors stay untouched. The disclosures are `compliance-posture.md` and `plugins/soleur/NOTICE`. #14067 (the outbound-request docs/legal disclosure) stays out of scope, as the brief says. |
| "Two new upstream providers" | Only one passes ADR-347 admission. | Admit `google/skills`. Scope out Microsoft with the reason recorded in the ADR amendment, the compliance-posture note, and #14084. |
| "sync-providers.mjs hydrate/check-updates pass" | `check-updates` cannot bootstrap a new provider. It downloads the *previous* archive by `archive_sha256`, and for an entry already at upstream HEAD it reports `unchanged`. | Bootstrap by hand-computing archive and license SHA-256 at the pinned SHA. Then run `hydrate --scan`, then `verify --scan`, then `check-updates --provider google-cloud`. The last one must report either `unchanged` or a clean `updated` candidate with no `blocked` entry. |
| "ADR-347: Adding any future permissive-license provider ... is a declarative entry" | This is true for the license and lock fields only. Google's `## Reporting Issues` sections need a strip rule, which is a code change. ADR-347 also states no structural admission test (self-contained markdown under zero egress). | Add an ADR-347 amendment recording the admission criteria (CTO ruling 8). |

## Problem Statement / Motivation

Soleur's provider router (`soleur:provider-skills`) currently covers Cloudflare and AWS Core. Founders who build on Google Cloud get no pinned, scanned, read-only reference docs, even though Google publishes an Apache-2.0 skill corpus that is updated daily. Microsoft's docs-generated pack is the obvious Azure counterpart. It is not admissible today, and recording why keeps the weekly sync and future planners from arguing it again.

## Proposed Solution

1. **Lock entry** (`plugins/soleur/providers.lock.json`): append the entry below.

   ```json
   {
     "id": "google-cloud",
     "display_name": "Google Cloud",
     "repo": "google/skills",
     "license": "Apache-2.0",
     "commit_sha": "b1e44180e3f334c1df0124e1eefdba3dc6508ffd",
     "archive_sha256": "86457762bdacb1677fa6aac6cdf96fc13d9a9b591b74966a25a00193e39afa0a",
     "license_sha256": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
     "notice_sha256": null,
     "last_verified": "<work-day UTC date>",
     "include_globs": ["skills/cloud/**/*.md"],
     "exclude_globs": [
       "skills/cloud/developing-genkit-go/**",
       "skills/cloud/developing-genkit-dart/**",
       "skills/cloud/agent-platform-migrate-from-ai-studio/**"
     ],
     "strip_rules": ["google-reporting-issues-sections"],
     "entry_skill": null,
     "scan_allowlist": [ /* the 6 net audited false positives in ## Scan Baseline */ ]
   }
   ```

2. **Strip rule** (`plugins/soleur/scripts/sync-providers.mjs`). No registry (CTO ruling 10): the rule name and the title regex each exist in exactly one place.
   - Export two constants: `GOOGLE_REPORTING_ISSUES_RULE = "google-reporting-issues-sections"` and `REPORTING_ISSUES_TITLE_RE = /^Reporting Issues$/i` (a reviewed literal with no `g`/`y` flag, so `.test()` keeps no `lastIndex` state). Build `ALLOWED_STRIP_RULES` from the constant: `new Set(["cloudflare-feedback-sections", GOOGLE_REPORTING_ISSUES_RULE])`.
   - Add and export `stripHeadingSections(content, titleRe)` with a JSDoc block. It is a new title-parameterised, fence-aware section stripper. It drops each ATX heading of level 2 to 6 that sits outside a fenced block and whose title matches `titleRe`, together with that section's body up to the next ATX heading of the same or higher level.
   - **Lexing (typescript-reviewer P1, a fail-open otherwise).** Split on `"\n"`. Lex each line on a CR-stripped copy (`raw.endsWith("\r") ? raw.slice(0, -1) : raw`) but push `raw`, so the bytes are kept. Match headings with `/^ {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$/`, which accepts 0–3 leading spaces and drops an ATX closing sequence, so `## Reporting Issues ##` and `## Reporting Issues\r` are both matched. Track backtick and `~~~` fences on the same CR-stripped copy.
   - **No byte normalisation.** Do not copy `stripCloudflareFeedbackSections`'s trailing `.replace(/\n{3,}/g, "\n\n").replace(/\s+$/, "\n")`. It rewrites bytes outside the removed section. The removed section takes its own trailing blank lines with it, so nothing needs re-collapsing. Set `modified` from a "section matched" flag, never from `out !== content`; a byte-diff flag would put §4(b) headers on clean files.
   - **ATX only.** The JSDoc states that setext headings (`Title\n---`) do not end a section, so a setext heading after a stripped section is over-stripped. That is fail-safe for the feedback property. Google's files use ATX headings, and Phase 1.3 greps for the setext shape so drift is noticed.
   - It has **no line-level URL drops**, so bare `/issues` URLs survive by construction (CLO follow-up ruling). Do not clone `stripCloudflareFeedbackSections`: its two line-level drops fire inside fences too. Leave that function byte-for-byte untouched.
   - The title match is exact, so a hypothetical `## Reporting Issues with Kueue` troubleshooting heading is NOT stripped. This keys the rule on the vendor section exactly as the CLO required.
   - In `scrubProviderFile`, behind `stripRules.includes(GOOGLE_REPORTING_ISSUES_RULE)`, call `stripHeadingSections(text, REPORTING_ISSUES_TITLE_RE)`. Apply `insertModHeader` only when `modified` is true.
   - **The verifier is the stripper.** Behind the same `stripRules.includes(GOOGLE_REPORTING_ISSUES_RULE)` guard, `verifyHydratedPack` asserts `stripHeadingSections(text, REPORTING_ISSUES_TITLE_RE).modified === false` on every hydrated file. On failure it fails closed with `strip_failed: google-reporting-issues-sections section survived in <rel>`. With one matcher, the write side and the read side cannot disagree about fences or titles (plan-sharp-edges: "a guard over a structured language must LEX it"; advisor recommendation, CTO ruling 3).
   - **Generic patterns stay unchanged** (CTO ruling 3: the rule is scoped to the provider unless the other packs are proven clean).
3. **Router body** (`plugins/soleur/skills/provider-skills/SKILL.md`):
   - Add a `google-cloud` row to the Supported Providers table.
   - In Step 1, add `google-cloud` to the ID list and add config hints (`app.yaml`, `cloudbuild.yaml`, `.gcloudignore`).
   - Add a Step 3 bullet: there is no umbrella router, so never list every skill. Narrow by keyword with `Glob` `path: "<pack-dir>/skills/cloud"`, `pattern: "*<keyword>*/SKILL.md"`, since directory names are product-prefixed (`gke-*`, `secops-*`, `agent-platform-*`, `google-cloud-*`). Or use `Grep` `pattern: "^description:.*<keyword>"`, `glob: "*/SKILL.md"` over the same path, which uses the upstream frontmatter as a free index (CTO F5).
   - In Step 1's hosted-Concierge hint, change the all-packs listing pattern from `"**/SKILL.md"` to `"*@*/.hydrated.json"`. With google-cloud baked, `**/SKILL.md` would return about 260 paths on every hosted turn.
   - Add Google LLC to the non-endorsement notice.
   - **The `description:` is unchanged** (CTO ruling 4).
4. **Legal records:**
   - Add a `plugins/soleur/NOTICE` entry for google/skills.
   - In `compliance-posture.md`, add a dated header comment (conditioned on merge), a `google-cloud` table row delegated to the lockfile, and a one-line Microsoft scope-out note citing #14084. Bump `last_updated`.
5. **Docs:** in the `plugins/soleur/README.md` `provider-skills` row, add Google Cloud to both the vendor list and the non-endorsement clause.
6. **Probe:** `scripts/probe-provider-skills.sh` requires `google-cloud`.
7. **ADR-347 amendment:** add a dated "Amendment 2026-12-13: provider admission criteria" section.

## Technical Considerations

- **Architecture:** no new trust boundary, egress host, container or code path into user data. The hosted bake (`apps/web-platform/Dockerfile`, `RUN node … sync-providers.mjs hydrate --dest /usr/local/share/soleur/providers --lock …`) and the weekly sync (`.github/workflows/scheduled-provider-skills-sync.yml`) iterate over every provider generically. Both were verified unchanged.
- **Image size:** the change adds about 10.3 MB of markdown (10,711,959 bytes measured over the full `skills/cloud` hydration, before the three exclusions) to the cached bake layer, which is within the aws-core precedent (CTO ruling 7). The PR's CI image build is the measurement point.
- **Submodules:** `google/skills` has 17 git submodules under `plugins/cloud/data-cloud/*` and `plugins/cloud/sre`. Codeload tarballs do not include submodule contents, and the include glob `skills/cloud/**` does not reach them, so there is no effect. This is recorded so that a future scope widening does not assume that submodule content exists.
- **Security:** every hydrated `.md` file goes through the full-corpus `skill-security-scan` (run-scan.sh, `SKILL_SECURITY_SCAN_OFFLINE=1`). Audited false positives are content-SHA-pinned in `scan_allowlist` with exact `rule_ids`. The 224 `.py`, 50 `.sh` and 71 `.yaml` upstream files are dropped by markdown-only extraction. The router already says to translate guidance and never run missing `./scripts/*`.
- **NFRs:** no runtime NFR changes. The CLI hydrate time for `google-cloud` (a 5.45 MB download plus about 1,125 file writes) is paid once per pinned SHA.

## Research Insights

**Premise Validation (Phase 0.6).**

- PR #14051 (onboarding) and PR #14060 (bump, v3.437.1) are both merged. `gh release view v3.437.1` returns the bump PR's title.
- #14066 and #14067 are open `deferred-scope-out` issues. They are context only, as the brief says.
- #14083 is this branch's draft PR, and the collision pre-check found no other open PR touching providers.
- ADR-347 exists at `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md`.
- The mechanism (a declarative lock entry) matches ADR-347's Decision, not a rejected alternative.
- Stale premise: the brief assumes `docs/legal` and Eleventy mirror changes. None are required (see Reconciliation).

**Property List (Phase 0.6b).**

- P1: A founder on any of the 7 CLI harnesses, or on hosted Concierge, can load pinned, read-only Google Cloud reference markdown through `soleur:provider-skills`.
- P2: Every hydrated byte is pinned (commit SHA, tarball SHA-256, LICENSE SHA-256) and scanned. No upstream executable reaches disk.
- P3: No upstream skill-feedback-filing directive reaches the agent (the ADR-347 GDPR rationale).
- P4: Legal attribution and posture records stay accurate and complete for every admitted provider.
- P5: A rejected upstream is recorded with reasons and re-evaluation criteria, so it is not re-litigated.

**Cut List (Phase 0.6b).**

- Widening `ALLOWED_LICENSES` and the lock schema for CC-BY-4.0: buys nothing in P1–P5 for an upstream that is non-functional under zero egress. Cut (CTO ruling 1 + CLO ruling 1).
- Editing the router `description:`: P1 is already covered by "third-party cloud provider platforms". Cut (CTO ruling 4).
- Amending the `LICENSE` carve-out text: P4 is already covered by its operative scope, "referenced in `providers.lock.json`". Cut (CLO ruling 2).
- A Soleur-side index or router skill for the 205 in-scope Google skills: P1 is covered by keyword-narrowed Glob/Grep discovery, so build one only if routing evals show misses. Cut (CTO dissent, ruling 2).
- C4 per-provider elements: there is no precedent for them, and the generic C4 text stays true. Cut (CTO ruling 8).
- `docs/legal` and Eleventy edits: P4 is covered by `compliance-posture.md` and `NOTICE`. Cut (CLO ruling 4).

**Value-proposition measurement (0.6c):** not applicable, because no cost or performance saving is claimed.

**Upstream evidence (verified 2026-12-13, Class R reads via `gh api` plus a tarball download into an isolated scratch dir):**

| | google/skills | MicrosoftDocs/agent-skills |
|---|---|---|
| HEAD evaluated | `b1e44180e3f334c1df0124e1eefdba3dc6508ffd` (2026-12-13T10:04Z, pushed daily) | `9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3` (2026-11-09) |
| GitHub SPDX | Apache-2.0 | CC-BY-4.0 |
| License files | root `LICENSE` only (sha256 `cfc7749b…3d30`); no NOTICE anywhere | `LICENSE` (CC-BY-4.0, sha256 `7183ef97…3f5e`), `LICENSE-CODE` (MIT), `ThirdPartyNotices.md`, trademark notice |
| Tarball | 5,451,122 B, sha256 `86457762…afa0a` | 10,482,031 B, sha256 `0594864f…2d132` |
| Skills | 234 SKILL.md under `skills/`; `skills/cloud`: 208 skills, 1,171 md, 10.53 MB | 201 SKILL.md, 433 md (18 MB) + 209 csv |
| Structure | self-contained reference markdown (+ excluded py/sh/yaml helpers) | URL-index tables; `compatibility: Requires network access`; fetch with `from=learn-agent-skill`; suggests installing the MCP server |
| Feedback directives | 3 `## Reporting Issues` sections, all in `skills/cloud/` | none found |
| Verdict | admit (`google-cloud`, `skills/cloud/**/*.md`) | scope out (#14084) |

**Relevant files:**

- `plugins/soleur/scripts/sync-providers.mjs`
  - `ALLOWED_LICENSES` and `ALLOWED_STRIP_RULES` at the top of the module
  - `validateLockfile`
  - `stripCloudflareFeedbackSections` and `scrubProviderFile`
  - `verifyHydratedPack` (its `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS` loop and the `apache_4b_missing` check)
  - the `check-updates` branch of `runCli`
- `plugins/soleur/test/provider-skills.test.ts`: the cloudflare strip fixtures and the `scrubProviderFile` unit tests.
- `scripts/probe-provider-skills.sh`: the `ids.includes(...)` assertion.
- `plugins/soleur/skills/provider-skills/SKILL.md`: the notice, the table, Step 1 and Step 3.
- `plugins/soleur/NOTICE`: the cloudflare block is the model, since that upstream also has no NOTICE and no copyright line.
- `knowledge-base/legal/compliance-posture.md`: §"External Hydrated Provider Skill Packs (Out-of-Git Lockfile Tier)" table and the 2026-12-12 header comment.
- `plugins/soleur/README.md`: the `provider-skills` row.
- `plugins/soleur/cursor/skills/soleur-provider-skills/SKILL.md`: generated from the canonical description by `plugins/soleur/scripts/sync-cursor-name-map.ts`. **Unchanged**, because the description is unchanged. Check with `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check`.
- `.github/workflows/pr-quality-guards.yml`: the `provider-skills-lockfile-guard` job runs `sync-providers.mjs verify --scan --jobs 4` on any PR touching the lockfile or the hydrator. That is this PR's live, real-upstream gate.

**Institutional learnings applied:**

- `knowledge-base/project/learnings/2026-12-12-provider-skills-sandbox-scanner-and-workflow-hardening.md`:
  - match the real `- **check-failed**` line, not stub text;
  - keep the `$1` stub signature;
  - gate the modification header on actual removal;
  - run live hydration against the real upstream, because stubs missed defects.
- `knowledge-base/project/learnings/best-practices/2026-10-24-gate-detection-substrate-map-before-glob-and-notice-unmerged-pin.md`: pin NOTICE attribution to a real SHA verified with `gh api`, and anchor NOTICE edits on the entry's tail paragraph.
- `knowledge-base/project/learnings/2026-04-19-skill-description-word-budget-tokenizer.md`: the gate is `bun test plugins/soleur/test/components.test.ts`, not `wc -w`. It is re-run to prove the description stays unchanged (green at baseline: 1669 pass).
- `knowledge-base/project/learnings/2026-10-29-a-ruling-cited-from-a-task-brief-is-not-on-the-issue-and-ruled-text-can-republish-a-retired-phrase.md`: cite only recorded rulings. The rulings live in `knowledge-base/project/specs/feat-one-shot-google-microsoft-providers-pack/decision-challenges.md` and are quoted on #14084.
- `knowledge-base/project/learnings/2026-08-04-a-proof-of-red-pinned-to-a-moving-ref-consumes-its-own-fix.md`: pin the immutable 40-char SHA and never `main`.

**Functional overlap (Phase 1.5b):**

- `google/skills` is the target itself.
- `microsoft/azure-skills` (MIT, bundles an MCP server plus a telemetry hook) is a possible Azure alternative. Substituting it is an `operator (scope)` item, recorded on #14084 and not evaluated here.
- `MicrosoftDocs/mcp` and `google/agents-cli` overlap only partially.
- Nothing was installed.

**Stack skills (Phase 1.5):** `soleur:typescript-node` matches (repo `tsconfig.json`). It applies to the `sync-providers.mjs` ESM edit.

**CLI verification (Phase 6 gate):** every `sync-providers.mjs` subcommand and flag used below (`hydrate`, `verify`, `check-updates`, `status`, `--provider`, `--dest`, `--lock`, `--scan`, `--jobs`, `--report-json`) is verified against the script's own usage header (`sync-providers.mjs` lines 11–14) and `parseCliArgs`.

## Stack Skills

- soleur:typescript-node

## Implementation Phases

### Phase 1 — Re-verify pins (Class R read; no repo writes)

1. Download `https://github.com/google/skills/archive/b1e44180e3f334c1df0124e1eefdba3dc6508ffd.tar.gz` into a fresh, empty scratch directory. Assert `sha256 == 86457762bdacb1677fa6aac6cdf96fc13d9a9b591b74966a25a00193e39afa0a`.
2. Extract the tarball into its own empty directory and assert `sha256(LICENSE) == cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`. Assert that no `NOTICE` file exists at the archive root.
3. Assert that exactly 3 files carry an exact-title Reporting Issues heading and that all are under `skills/cloud/` (CTO ruling 3's condition). Use the exact grep `grep -rlE '^ {0,3}#{2,6}[[:space:]]+Reporting Issues([[:space:]]+#+)?[[:space:]]*$'`, not a prefix grep, which would also count `## Reporting Issues with …`. Also grep for the setext shape (a `Reporting Issues` line followed by a `---` or `===` line) and for CRLF files; expect 0 of each.
4. If either hash mismatches, **stop**. Codeload regeneration is the known risk class; the `Sharp Edges` section describes the response.

### Phase 2 — Strip rule, tests first (cq-write-failing-tests-before)

1. In `plugins/soleur/test/provider-skills.test.ts`, write the Guard 1 mutation-matrix tests listed in the Guard Contract **before** the implementation. Use synthetic fixtures only (cq-test-fixtures-synthesized-only), modelled on the Google section shape, never copied upstream text.
2. Implement the strip rule in `plugins/soleur/scripts/sync-providers.mjs`: the two exported constants, `ALLOWED_STRIP_RULES` built from the rule constant, the exported `stripHeadingSections`, the `scrubProviderFile` branch, and the re-strip-is-no-op check in `verifyHydratedPack`. Add the new exports to the test file's import list. The test imports a `.mjs` with no `.d.ts`, so a missing export surfaces as `undefined is not a function` at runtime, not as a type error.
3. `bun test plugins/soleur/test/provider-skills.test.ts` turns green.

### Phase 3 — Lock entry + live hydrate/scan

1. Append the `google-cloud` entry, with `scan_allowlist: []` and `last_verified` set to the work-day UTC date.
2. Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider google-cloud --dest "$(mktemp -d)" --scan --jobs 8`.
3. For each un-allowlisted `HIGH-RISK` finding, read the file and audit it:
   - **False positive:** add a `scan_allowlist` entry: the path, the `content_sha256` of the *hydrated* (post-strip) bytes, the exact `rule_ids`, and `reason: "Audited <date>: <why benign>"`.
   - **True positive:** **stop**, and exclude the file via `exclude_globs` with a reason recorded in the PR body.

   The planning-time trial scan's findings seed this list; see `## Scan Baseline`.
4. Re-run until it prints `SOLEUR_PROVIDER_PACK_STATUS id=google-cloud … files=<N>` and exits 0.
5. Run `node plugins/soleur/scripts/sync-providers.mjs verify --provider google-cloud --scan --jobs 8`. It must print `SOLEUR_PROVIDER_VERIFY_OK id=google-cloud … modified=3`.
6. Run `node plugins/soleur/scripts/sync-providers.mjs check-updates --provider google-cloud --scan --report-json "$(mktemp)"`. The report must have `blocked == []`. `unchanged` is expected when HEAD has not moved; otherwise there must be a clean `updated` candidate. **Do not pass `--write-lock`**: the pin is fixed by CTO ruling 6.
7. Run the full-lock regression: `node plugins/soleur/scripts/sync-providers.mjs verify --scan --jobs 8` across all three providers, which mirrors the PR guard job.

### Phase 4 — Router, legal and docs surfaces

1. `plugins/soleur/skills/provider-skills/SKILL.md`:
   - Notice: "…Cloudflare, Inc., Amazon Web Services, Inc., or Google LLC…".
   - Table row: `| \`google-cloud\` | [google/skills](https://github.com/google/skills) | Apache-2.0 | Google Cloud (\`skills/cloud\`): BigQuery, Cloud Run, GKE, Cloud SQL/AlloyDB/Spanner, IAM, networking, observability, Agent Platform, security operations |`. Describe the scope by area; give no skill count (CLO ruling 2, the #7349 count-drift class).
   - Step 1: add the ID and the config hints, and change the hosted all-packs listing pattern to `*@*/.hydrated.json`.
   - Step 3: add the keyword-narrowing bullet (Proposed Solution 3).
2. `plugins/soleur/NOTICE`: append a block after the aws-core block.

   ```text
   google/skills (external hydrated provider pack — not committed in git)
     License: Apache-2.0
     URL: https://github.com/google/skills
     Pinned in: plugins/soleur/providers.lock.json (id: google-cloud)
     Description: Upstream Apache-2.0 Google Cloud skills (`skills/cloud/**/*.md`)
       hydrated on demand on CLI harnesses and baked read-only at image-build time
       for hosted Concierge via plugins/soleur/scripts/sync-providers.mjs.
     Modifications: Markdown-only allowlist (executable helper scripts, YAML/JSON
       assets, plugin bundles, non-cloud skill areas, and three skills whose
       upstream instructions pipe a remote installer to a shell excluded); upstream
       `## Reporting Issues` skill-feedback sections stripped with prominent
       Apache-2.0 §4(b) modification notices on every modified file; upstream
       `LICENSE` preserved verbatim inside each hydrated pack (no upstream NOTICE).
       Soleur is independent of and not endorsed by Google LLC.
     Full licence text: licenses/Apache-2.0.txt
   ```

3. `knowledge-base/legal/compliance-posture.md`:
   - Bump `last_updated: <work date>`.
   - Prepend a header comment.

     ```text
     <!-- 2026-12-13: PR #14083 (conditioned on merge, void if unmerged) — Admitted `google/skills` as provider `google-cloud` (`skills/cloud/**/*.md`, Apache-2.0, no upstream NOTICE) with deterministic `## Reporting Issues` section stripping and Apache-2.0 §4(b) notices; NOTICE entry added; LICENSE carve-outs unchanged. Evaluated and did not admit `MicrosoftDocs/agent-skills` (CC-BY-4.0 outside the ADR-347 allowlist; live-fetch URL-index structure; #14084). Zero GDPR impact: no new Processing Activity, personal-data category, sub-processor, or Chapter V transfer; hydration hosts unchanged; no docs/legal changes. Internal v1 CLO-agent ruling; draft material for counsel review, not legal advice. -->
     ```

   - Append a table row after `aws-core`.

     ```text
     | `google-cloud` | github.com/google/skills | Apache-2.0 | Canonical in `plugins/soleur/providers.lock.json` (`id: google-cloud`) | Markdown-only (`skills/cloud/**/*.md` minus three remote-installer skills, executables excluded, upstream `## Reporting Issues` sections stripped with Apache-2.0 §4(b) notices, verbatim `LICENSE`; no upstream NOTICE) | active |
     ```

   - Add one line under the table.

     ```text
     `MicrosoftDocs/agent-skills` evaluated 2026-12-13, not admitted (CC-BY-4.0 outside the allowlist; live-fetch structure) — #14084.
     ```

4. `plugins/soleur/README.md`, the `provider-skills` row: "(Cloudflare, AWS Core, Google Cloud; Soleur is independent of and not endorsed by those vendors)".
5. `scripts/probe-provider-skills.sh`: require `google-cloud` in the ID assertion, with a matching error message.

### Phase 5 — ADR-347 amendment

Append `## Amendment 2026-12-13: provider admission criteria` to ADR-347. It records:

1. The admission test:
   - the SPDX license is in `ALLOWED_LICENSES`;
   - the markdown is self-contained and works under hosted zero egress;
   - the include scope is narrowed to the platform the router names;
   - every upstream skill/product feedback-filing directive is removed by a deterministic strip rule with a rule-scoped fail-closed verifier.
2. `google-cloud` admitted, scoped to `skills/cloud/**`, with strip rule `google-reporting-issues-sections` and three excluded skill directories (`developing-genkit-go`, `developing-genkit-dart`, `agent-platform-migrate-from-ai-studio`). Reason: vendor remote-installer `curl | bash` / `bash <(curl …)`; a true positive, so it cannot be allowlisted under ADR-347 Decision 1 ("audited false positives").
3. `MicrosoftDocs/agent-skills` rejected for both reasons, with a link to #14084. Admitting CC-BY-4.0 needs its own ADR, because it changes the license model.
4. **Re-audit runbook (CTO F1).** If the weekly sync blocks google-cloud on an allowlisted path, re-audit the changed bytes and re-hash from `.hydrated.json`. Land the new hash in a separate PR to main, never as a human commit on `ci/provider-skills-sync`, which would freeze every provider's bump. If the same path is re-blocked twice in 30 days, move it to `exclude_globs`.
5. **Reviewer recipe (CTO F2).** Review a sync PR's content change by hydrating the old and new lock entries into two temp dirs and running `git diff --no-index --stat <old>/skills/cloud <new>/skills/cloud`. Do not rely on GitHub's compare UI or API, which truncates at 300 files; one week of google churn already reached that limit.

Use `soleur:architecture` conventions and keep the ADR's `status: active`.

### Phase 6 — Full gate sweep

Run each and confirm it is green:

- `bun test plugins/soleur/test/provider-skills.test.ts`
- `bun test plugins/soleur/test/components.test.ts` (unchanged budget)
- `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check`
- `bash scripts/probe-provider-skills.sh`
- `bash plugins/soleur/test/c4-count-parity.test.sh`
- `cd apps/web-platform && npx vitest run test/provider-skills-sandbox.test.ts`

## User-Brand Impact

- **If this lands broken, the user experiences:** one of two things.
  - On a local CLI harness, `node sync-providers.mjs hydrate --provider google-cloud` prints `SOLEUR_PROVIDER_PACK_STATUS … state=error`, and the Google Cloud reference guides are unavailable.
  - Worse, if the `archive_sha256` or `license_sha256` were wrong, the hosted Concierge image build (`apps/web-platform/Dockerfile` bake step) would fail closed and block a web-platform release. The `provider-skills-lockfile-guard` PR job (`verify --scan` against the real upstream) catches this before merge.
- **If this leaks, the user's workflow and code are exposed via:** an upstream markdown file carrying a prompt-injection or a feedback-filing directive. On a CLI harness with egress, the agent could follow it and post founder code or logs to a public GitHub tracker. Mitigations: full-corpus `skill-security-scan` with fail-closed `HIGH-RISK` handling, deterministic `## Reporting Issues` stripping with a rule-scoped verifier, the pinned SHA, and human-reviewed weekly sync with no auto-merge.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** this adds more third-party content under an existing, already reviewed trust boundary. The change adds no new code path to user data, no new egress host and no new persona permission, and every control that bounds the single-user-incident class (scan, strip, pin, read-only bake, human sync review) was reviewed at `single-user incident` tier in PR #14051. The residual risk is the aggregate pattern of upstream drift, which the weekly sync governs.

## Observability

Plugin-side CLI code (`plugins/soleur/scripts/sync-providers.mjs`) runs on the founder's own machine. The layer-7 surface emits stdout status lines, not Sentry events (hr-observability-layer-citation: layer 7, customer CLI; layer 4, CI job logs for the PR guard and weekly sync).

```yaml
liveness_signal:
  what: "Weekly scheduled-provider-skills-sync.yml check-updates run across all lock providers (now including google-cloud), plus the pr-quality-guards provider-skills-lockfile-guard verify --scan job on every lockfile/hydrator PR"
  cadence: "weekly (cron) + per-PR"
  alert_target: "deduplicated GitHub issue filed by the sync workflow's blocked-provider loop (report.blocked) and a red required PR check"
  configured_in: ".github/workflows/scheduled-provider-skills-sync.yml; .github/workflows/pr-quality-guards.yml (provider-skills-lockfile-guard)"

error_reporting:
  destination: "CI job logs + sync-workflow-filed GitHub issue (CI layer); stdout SOLEUR_PROVIDER_PACK_STATUS state=error on the founder's CLI (plugin layer 7, no Sentry by design per ADR-347)"
  fail_loud: "sync-providers.mjs exits non-zero with strip_failed / apache_4b_missing / scan_failed / archive or license sha mismatch messages; Docker bake RUN step fails the image build"

failure_modes:
  - mode: "Upstream adds a new feedback section variant the strip rule does not match (e.g. a renamed heading)"
    detection: "full-corpus skill-security-scan on the weekly sync candidate + mandatory human review of the sync PR (no auto-merge)"
    alert_route: "sync PR reviewer; blocked-provider issue if scan HIGH-RISK"
  - mode: "Upstream re-adds or edits a ## Reporting Issues section"
    detection: "stripped deterministically at hydrate; the rule-scoped verifier fails closed with strip_failed if any survives"
    alert_route: "weekly sync blocked-provider issue / red PR guard"
  - mode: "Codeload tarball regenerated so archive_sha256 no longer matches"
    detection: "downloadTarball sha mismatch in PR guard, weekly sync, Docker bake and CLI hydrate"
    alert_route: "red PR check / blocked-provider issue / failed image build"
  - mode: "Upstream LICENSE changed or NOTICE added"
    detection: "check-updates license_changed / notice_added blocked reasons"
    alert_route: "blocked-provider issue with the CLO legal_note"

logs:
  where: "GitHub Actions run logs for both workflows; founder's terminal stdout for CLI hydrate"
  retention: "GitHub Actions default log retention (90 days); CLI output is ephemeral"

discoverability_test:
  command: bash scripts/probe-provider-skills.sh
  expected_output: "PROVIDER_SKILLS_PROBE_OK"
```

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-347** with a dated "Amendment 2026-12-13: provider admission criteria" (Phase 5). This is an extension of an existing ADR, not a new decision record: it states the structural admission test the original "declarative entry" consequence left implicit, and records one admission and one rejection. No new ordinal is claimed.

### C4 views

**No C4 change.** I read all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and enumerated:

- **(a) External human actors:** none new. The founder/operator actor is unchanged, and Google publishes the upstream but receives no data.
- **(b) External systems:** the upstream fetch goes to GitHub, which is already modelled (`model.c4` `github = system "GitHub"`). No per-upstream-repo elements exist; cloudflare/skills and aws/agent-toolkit-for-aws are unmodelled by precedent. Google is not a runtime system Soleur talks to.
- **(c) Containers and data stores:** the `skills` container description ("114 workflow skills … provider-skills … hydrating SHA256-verified markdown-only provider packs") stays true, since no skill is added. The `api` container text ("markdown-only Apache-2.0 provider skill packs") stays true, since Google is Apache-2.0.
- **(d) Access relationships:** unchanged. Read-only file tools still run under `/usr/local/share/soleur/providers/`.

`bash plugins/soleur/test/c4-count-parity.test.sh` was run at plan time with result `Passed: 13, Failed: 0`. No count embedded in `model.c4` moves: the skill count is unchanged and no monitor or workflow is added.

### Sequencing

Ship the ADR amendment in this PR. It is true at merge.

## Guard Contract

### Guard 1 — google-reporting-issues-sections strip + rule-scoped verifier

**Property.** For every provider whose lock entry declares `google-reporting-issues-sections`, no hydrated `.md` file contains an ATX heading of level 2 to 6 (0–3 leading spaces, optional closing `#`s, LF or CRLF) titled exactly `Reporting Issues` outside a fence. Every file the rule modified carries `APACHE_MOD_HEADER` immediately after any frontmatter. Every byte outside the removed sections is preserved, except the blank lines `insertModHeader` already trims after the frontmatter.

**Assembly.**

- **Write chokepoint.** `scrubProviderFile(rawContent, stripRules)` is the single function every kept `.md` entry passes through inside `hydrateProvider`. That covers both the fresh-download path and the `parsedEntries` path used by `check-updates`.
- **Read chokepoint.** `verifyHydratedPack(packDir, provider)` is reached from three places: after every hydrate, from the `verify` command, and from the cached-pack fast path.
- **Declaration.** The rule name must pass the `validateLockfile` check against `ALLOWED_STRIP_RULES`, which is built from `GOOGLE_REPORTING_ISSUES_RULE`.
- **One matcher.** Both chokepoints guard on `stripRules.includes(GOOGLE_REPORTING_ISSUES_RULE)` and call `stripHeadingSections(text, REPORTING_ISSUES_TITLE_RE)`. The verifier requires `modified === false`.

That makes two chokepoints (write and read) plus one declaration gate. The guard must hold at both chokepoints.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Write side: delete the `GOOGLE_REPORTING_ISSUES_RULE` branch from `scrubProviderFile`, or make the stripper stop after its first match. Fixture: a synthetic tarball with two files, the second carrying **two** `## Reporting Issues` sections | RED: `hydrateProvider` fails with `strip_failed`, because the verifier finds a surviving section |
| 2 | Verifier dispatch: change the verifier's guard to check a wrong constant, and keep the strip. Then tamper a hydrated file by appending `## Reporting Issues` and re-hashing `.hydrated.json`, as the existing tamper test does | RED: `expect(() => verifyHydratedPack(res.packDir, provider)).toThrow(/strip_failed/)`, called directly. The CLI `verify` re-hydrates into a fresh temp dir and would never read the tampered pack |
| 3 | Heading lexer: revert the CR-strip, the `{0,3}` indent or the closing-`#` handling to the Cloudflare `/^(#{1,6})\s+(.*)$/` shape. Fixtures: `## Reporting Issues\r\n…`, a heading indented by 3 spaces and `## Reporting Issues ##` | RED: each fixture must be stripped (`modified === true`); the reverted lexer leaves it, so stripper and verifier both pass it silently |
| 4 | New wiring: the header is inserted on an unmodified file | RED: an unmodified file returns `modified === false` and no header (the existing "clean files unmodified with no §4(b) header" test shape) |
| 5 | Section terminator and byte preservation: the stripper consumes to EOF instead of stopping at the next heading of the same or higher level, or a global whitespace normalisation is added | RED: both the prefix before the removed section and the following `## Supporting Links` section are byte-identical, including a run of 3 blank lines in the prefix (the google-agents-cli-onboarding shape) |
| 6 | Title regex pin: widen `REPORTING_ISSUES_TITLE_RE` to a prefix match, or narrow it so `Reporting Issues` no longer matches | RED: a unit test pins matches (`Reporting Issues`, `reporting issues`) and non-matches (`Reporting Issues with Kueue`, `Reporting`) |
| 7 | must-PASS, one fixture: a `## Reporting Issues` line inside a backtick fence and inside a `~~~` fence, a `## Reporting Issues with Kueue` heading, and a bare `` `https://github.com/kubernetes-sigs/kueue/issues` `` line (the CLO follow-up). Paired RED arm: swapping the verifier to a whole-text `/^#{2,6}\s+Reporting Issues\b/im` regex fails this test | PASS: the file is not modified and verify passes |
| 8 | must-PASS: a `cloudflare`-style provider that does NOT declare the rule, hydrating a file containing `## Reporting Issues` → no strip, and the verifier passes (the rule-scoped, not generic, contract) | PASS |

**Harness rows.** These are one-time manual mutation checks recorded in the PR body (AC6). They are not committed tests, because each one edits the suite itself.

| # | Suite edit | Expected |
|---|---|---|
| H1 | Remove the `## Reporting Issues` section from the row 1 fixture (so it is canonical-clean) while keeping the `modified === true` assertion | RED: proves the strip test is not satisfiable by a no-op |
| H2 | Replace row 2's `.toThrow(/strip_failed/)` with `.not.toThrow()` | RED: proves the tamper test actually exercises the verifier |

**Anchor.** The rule and its tests land in the same diff, so the diff alone proves only internal consistency. The out-of-commit anchor is `verify --provider google-cloud --scan` against the real `google/skills` tarball at the pinned SHA, whose bytes this PR cannot edit. Run at work time, it must report `modified=3` (AC2). Phase 1.3's exact grep independently counts 3 exact-title files, so a shared-matcher weakening that strips fewer than 3 shows up as `modified<3`. The `provider-skills-lockfile-guard` CI job checks only the exit code, so it proves "no section survives the shared matcher", not the count. Row 6's regex pin and row 3's lexer fixtures cover shared-matcher weakening inside the suite.

### Guard 2 — probe requires google-cloud

**Property.** `scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK` only if the validated lockfile contains every admitted provider ID: `cloudflare`, `aws-core` and `google-cloud`.

**Assembly.** There is one chokepoint, the inline Node block that calls `validateLockfile` and then asserts the `ids.includes(...)` conjunction. Its inputs are the committed `plugins/soleur/providers.lock.json` and the hydrator's exported validator.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `google-cloud` entry from a temp copy of the lockfile and point the probe at it | RED (throws `expected cloudflare, aws-core and google-cloud`) |
| 2 | Dispatch: corrupt the temp lockfile so `validateLockfile` throws (e.g. `schema_version: 2`) | RED |
| 3 | Second member: keep `google-cloud`, drop `aws-core` (an assertion short-circuiting on the first new ID would pass) | RED |

Rows 2 and 3 exercise existing behaviour. They stay because `scripts/lint-guard-contract.py` requires at least 3 mutation rows per guard (plan-review simplicity finding 14, not applied for that reason).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Onboard the next external providers pack into plugins/soleur/providers.lock.json following ADR-347" | Phase 3 lock entry | mapped |
| 2 | "Two new upstream providers: <https://github.com/google/skills> and <https://github.com/MicrosoftDocs/agent-skills/>" | google: Phases 1–4; Microsoft: evaluated, Phase 5 ADR amendment + compliance note + #14084 | mapped (Microsoft: descoped — justification: fails ADR-347 license allowlist and self-contained-structure criteria; CTO + CLO rulings; the brief directs "scope it out with the reason rather than force it in") |
| 3 | "Follow the same pattern as the aws-core provider onboarding and lockfile bump merged 2026-12 (v3.437.1)" | Files to Edit mirror #14051's per-provider surfaces + #14060's compliance-posture delegation | mapped |
| 4 | "including any compliance-posture / docs/legal third-party disclosures and Eleventy mirrors the ADR requires for a new provider" | Phase 4.2–4.3 (NOTICE, compliance-posture); docs/legal + Eleventy: none required (CLO ruling 4) | mapped |
| 5 | "verify license" | Phase 1.2 + Research Insights upstream table | mapped |
| 6 | "pin commit SHA" | Phase 1.1 / lock `commit_sha` (CTO ruling 6) | mapped |
| 7 | "scoped content paths" | `include_globs: ["skills/cloud/**/*.md"]` (CTO ruling 2) | mapped |
| 8 | "sync-providers.mjs hydrate/check-updates pass" | Phase 3.2–3.7 | mapped |
| 9 | "the two open follow-ups about documenting sync-providers.mjs hydrate outbound GitHub requests and gating check-updates on scoped content diff stay out of scope" | #14067, #14066 untouched | mapped (honoured as exclusion) |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `plugins/soleur/providers.lock.json` google-cloud entry | asks 1, 5–7 | asked |
| `plugins/soleur/NOTICE` entry | ask 4 ("third-party disclosures") | asked |
| `knowledge-base/legal/compliance-posture.md` row + header + Microsoft note | ask 4 ("compliance-posture") | asked |
| `plugins/soleur/skills/provider-skills/SKILL.md` table/notice/steps | ask 3 ("same pattern as the aws-core provider onboarding" — #14051 edited this file per provider) | asked |
| `plugins/soleur/README.md` provider-skills row | ask 3 (same; #14051 edited this row) | asked |
| `scripts/probe-provider-skills.sh` google-cloud assertion | — | inferred — justification: the probe is the plan's `discoverability_test`; without the ID it passes green on a dropped entry (CTO ruling 5) |
| `plugins/soleur/scripts/sync-providers.mjs` strip rule + rule-scoped verifier | — | inferred — justification: ADR-347's GDPR control and compliance-posture's "deterministically stripped" claim become false for the tier without it (CLO ruling 3, CTO ruling 3) |
| `plugins/soleur/test/provider-skills.test.ts` Guard 1 tests | — | inferred — justification: cq-write-failing-tests-before + Guard Contract enforcement for the new strip rule |
| ADR-347 amendment | ask 2 ("If either upstream fails the ADR's admission criteria ... the plan must say so and scope it out with the reason" — from the brief context) + wg-architecture-decision-is-a-plan-deliverable | asked |
| Tracking issue #14084 (already filed) | ask 2 (scope-out with reason) + wg-when-deferring-a-capability-create-a | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `knowledge-base`, `scripts`
- Planned files: 9 | Estimated changed lines: ~420 (lock ~25 + scan allowlist entries, hydrator ~90, tests ~200, SKILL.md ~10, NOTICE ~18, compliance-posture ~6, README 1, probe 3, ADR ~25)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Edit

- `plugins/soleur/providers.lock.json`: append the `google-cloud` entry with its audited `scan_allowlist`.
- `plugins/soleur/scripts/sync-providers.mjs`: the exported `GOOGLE_REPORTING_ISSUES_RULE` and `REPORTING_ISSUES_TITLE_RE` constants, `ALLOWED_STRIP_RULES` built from the rule constant, the exported `stripHeadingSections`, the `scrubProviderFile` branch, and the re-strip-is-no-op check in `verifyHydratedPack`.
- `plugins/soleur/test/provider-skills.test.ts`: Guard 1 rows 1–8, using synthetic fixtures. H1/H2 are manual mutation checks, not committed.
- `plugins/soleur/skills/provider-skills/SKILL.md`: the non-endorsement notice, a table row, Step 1 IDs, config hints and the hosted listing pattern, and a Step 3 keyword-narrowing bullet. **`description:` unchanged.**
- `plugins/soleur/NOTICE`: the google/skills attribution block.
- `knowledge-base/legal/compliance-posture.md`: `last_updated`, the header comment, the table row and the Microsoft scope-out note.
- `plugins/soleur/README.md`: the `provider-skills` row's vendor list and non-endorsement clause.
- `scripts/probe-provider-skills.sh`: the `google-cloud` ID requirement.
- `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md`: the dated amendment.

**Verified NOT edited:**

- `LICENSE` and `plugins/soleur/LICENSE` (CLO ruling 2)
- `docs/legal/**` and the Eleventy legal mirrors (CLO ruling 4)
- `plugins/soleur/test/components.test.ts`, whose budget is unchanged (CTO ruling 4)
- `plugins/soleur/cursor/skills/soleur-provider-skills/SKILL.md`, which is generated from the unchanged description
- `apps/web-platform/Dockerfile` and `.github/workflows/scheduled-provider-skills-sync.yml`, which are both generic
- the C4 model files
- `knowledge-base/engineering/policies/content-vendoring.md`, whose wording is generic

## Files to Create

- None. #14084 is already filed.

## Open Code-Review Overlap

1 open scope-out touches these files: #14066 (gate `check-updates` on scoped content diff and emit `modified_count`, which touches `sync-providers.mjs`). **Acknowledge.** The brief explicitly puts it out of scope, and this plan does not touch the `check-updates` diff logic. #14067 (docs/legal outbound-request disclosure) is labelled `code-review` but touches no planned file. **Acknowledge**, per the brief.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [ ] AC1: `plugins/soleur/providers.lock.json` contains a `google-cloud` entry with:
  - `repo: google/skills`
  - `commit_sha: b1e44180e3f334c1df0124e1eefdba3dc6508ffd`
  - `archive_sha256: 86457762bdacb1677fa6aac6cdf96fc13d9a9b591b74966a25a00193e39afa0a`
  - `license_sha256: cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`
  - `notice_sha256: null`
  - `include_globs: ["skills/cloud/**/*.md"]`
  - `exclude_globs` equal to exactly the three directories from CTO ruling 9
  - `strip_rules: ["google-reporting-issues-sections"]`
  - `entry_skill: null`

  Verify with `jq '.providers[] | select(.id=="google-cloud")' plugins/soleur/providers.lock.json`.
- [ ] AC2: `node plugins/soleur/scripts/sync-providers.mjs verify --provider google-cloud --scan --jobs 8` exits 0 and prints `SOLEUR_PROVIDER_VERIFY_OK id=google-cloud` with `files=1125` and `modified=3`.
- [ ] AC3: `node plugins/soleur/scripts/sync-providers.mjs check-updates --provider google-cloud --scan --report-json <f>` exits 0, and `jq '.blocked | length' <f>` prints `0`.
- [ ] AC4: Full-lock `verify --scan` exits 0 for all three providers, so the cloudflare and aws-core packs are byte-unaffected by the rule-scoped verifier.
- [ ] AC5: `google-cloud` has exactly the 6 net `scan_allowlist` entries from `## Scan Baseline` (fewer only if upstream bytes no longer fire), and none of them names one of the four true-positive installer files. Every entry names a file under `skills/cloud/`, carries a 64-hex `content_sha256` of the post-strip bytes, exact `rule_ids`, and an `Audited <date>:` reason.
- [ ] AC6: `bun test plugins/soleur/test/provider-skills.test.ts` passes, including Guard 1 rows 1–8. Each RED row and harness rows H1/H2 were observed red against a mutation before the fix landed, and the PR body records that.
- [ ] AC7: `bun test plugins/soleur/test/components.test.ts` passes with `SKILL_DESCRIPTION_WORD_BUDGET` unchanged at its main value, and the `description:` line of `provider-skills/SKILL.md` is byte-identical to `origin/main`. Verify with `git diff origin/main...HEAD -- plugins/soleur/skills/provider-skills/SKILL.md | grep -c '^[-+]description:'` → `0`.
- [ ] AC8: `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` prints `cursor-name-map ok`.
- [ ] AC9: `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`, and with a temp lock that has `google-cloud` removed it fails (Guard 2 row 1).
- [ ] AC10: `plugins/soleur/NOTICE` has a `google/skills` block naming `id: google-cloud`, `skills/cloud/**/*.md`, the `## Reporting Issues` removal, and "not endorsed by Google LLC". It has no `Copyright` line, because none appears upstream.
- [ ] AC11: In `compliance-posture.md`:
  - the `google-cloud` table row delegates the pin to the lockfile;
  - the dated header comment says "conditioned on merge";
  - a Microsoft scope-out line cites #14084;
  - `last_updated` is bumped.
- [ ] AC12: `git diff --name-only origin/main...HEAD` lists none of: `LICENSE`, `plugins/soleur/LICENSE`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `plugins/soleur/test/components.test.ts`, `apps/web-platform/Dockerfile`, `.github/workflows/scheduled-provider-skills-sync.yml`.
- [ ] AC13: ADR-347 carries `## Amendment 2026-12-13: provider admission criteria`, naming `google-cloud`, `MicrosoftDocs/agent-skills`, `#14084` and `google-reporting-issues-sections`.
- [ ] AC14: `provider-skills/SKILL.md` names `google-cloud` in the table, Step 1 and Step 3. Its non-endorsement notice names Google LLC, Step 3 tells the agent never to list every Google skill, and the hosted listing hint uses `*@*/.hydrated.json`. The `plugins/soleur/README.md` `provider-skills` row names Google Cloud.
- [ ] AC15: The PR body uses `Ref #14084` (not `Closes`). It carries a `## Changelog` section with a `semver:minor` label (a new provider capability), and a post-merge note that the Concierge image delta is measured in the release build (CTO ruling 7).

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on 10 items (see `decision-challenges.md`). The first 8 were:

- scope Microsoft out (#14084);
- `google-cloud` with `skills/cloud/**/*.md` and `entry_skill: null`;
- a deterministic `google-reporting-issues-sections` strip rule with a rule-scoped verifier;
- the router description and budget unchanged;
- the probe extended;
- the SHA pinned at `b1e44180…`;
- no Dockerfile change;
- an ADR-347 amendment and no C4 change.

Two follow-up rulings: ruling 9 excludes the three remote-installer skill directories, and ruling 10 replaces the strip-rule registry with two exported constants.

### Legal

**Status:** reviewed
**Assessment:** The CLO agent ruled:

- Microsoft is not admissible as written: CC-BY-4.0 is outside the allowlist, and the live-fetch structure bypasses pin, scan and egress posture.
- Google is admissible; it needs a NOTICE entry, and the LICENSE carve-outs stay unchanged.
- Deterministic `## Reporting Issues` removal is required, with a verifier keyed on the section and not on bare `/issues` URLs.
- The gke-kueue OSS escalation line is retained verbatim.
- The compliance-posture row, header comment and Microsoft note are required.
- No `docs/legal` or Eleventy change.
- "Google Cloud" is acceptable nominative use with the `skills/cloud/**` scope and the non-endorsement notice adjacent.

These are internal v1 rulings, draft material, and not legal advice.

### Product/UX Gate

Not applicable. The Product domain was assessed NONE: no UI-surface file is in Files to Edit or Files to Create (the mechanical override did not fire), and the change is a reference-doc pack behind an existing router.

**GDPR gate (Phase 2.7):** the canonical regex does not match any planned file. Trigger (d), a plugin update distributing new third-party content, fires nominally. The CLO agent's ruling 4 is the determination: no new Processing Activity, personal-data category, sub-processor or Chapter V transfer, because the distributed bytes are public third-party docs. `soleur:gdpr-gate` re-runs on the diff at `soleur:review`.

**IaC (Phase 2.8), Encryption Posture (2.11), Task Design (2.9.3):** none apply. There is no new infrastructure, persistent store, cross-component connection, or autonomous-task surface; the existing workflows are reused unchanged.

## Test Scenarios

- **unit:** given a SKILL.md with frontmatter, a prefix holding a run of 3 blank lines, `## Reporting Issues` and then `## Supporting Links`, when it is scrubbed with `["google-reporting-issues-sections"]`, then the section is gone, the header sits right after the frontmatter, the prefix and `Supporting Links` are byte-identical, and a second pass returns `modified === false`.
- **unit:** CRLF, 1–3-space-indented and closing-`##` variants are each stripped (Guard 1 row 3).
- **unit:** given a file with no section, when it is scrubbed, then `modified === false` and there is no header.
- **unit:** the must-PASS fixture (fences, `with Kueue` heading, bare kueue `/issues` URL) is unmodified (row 7).
- **unit:** `REPORTING_ISSUES_TITLE_RE` match and non-match pins (row 6).
- **integration** (synthetic tarball through `hydrateProvider`):
  - a declared rule with two files, the second carrying two sections → both stripped, `modified_files` has length 1, and verify passes;
  - a tampered, re-hashed manifest → a direct `verifyHydratedPack` call throws `strip_failed`;
  - a cloudflare-style provider without the rule → the section is retained and verify passes.
- **integration** (live, out-of-commit anchor): `verify --provider google-cloud --scan` against the real pinned tarball → `files=1125`, `modified=3`, exit 0.
- **regression:** full-lock `verify --scan` stays green for `cloudflare` and `aws-core`.

## Scan Baseline

Planning-time scans ran at the pinned SHA in isolated scratch dirs. The first was `hydrate --scan` over all of `skills/**/*.md` (16 HIGH-RISK; the first was an `ads/` file). The second was a per-file `run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`) over the `skills/cloud/**/*.md` hydration: **1,171 files, 1,145 LOW-RISK, 13 REVIEW, 13 HIGH-RISK.** The 13 HIGH-RISK hits were classified as follows.

**True positives, excluded (CTO ruling 9).** These four hits are real remote-script runs, so the three directories go to `exclude_globs`, which removes 46 md files:

| File | Rule | Matched line |
|---|---|---|
| `skills/cloud/agent-platform-migrate-from-ai-studio/SKILL.md` | fetch-process-sub-shell | `bash <(curl -sSL https://storage.googleapis.com/cloud-samples-data/adc/setup_adc.sh)` |
| `skills/cloud/developing-genkit-dart/SKILL.md` | fetch-pipe-shell | `curl -sL cli.genkit.dev \| bash # Native CLI` |
| `skills/cloud/developing-genkit-go/SKILL.md` | fetch-pipe-shell | `curl -sL cli.genkit.dev \| bash` |
| `skills/cloud/developing-genkit-go/references/getting-started.md` | fetch-pipe-shell | `curl -sL cli.genkit.dev \| bash` |

No in-scope skill outside the three directories links into them: a `grep` for the three directory names over the hydrated `skills/cloud` returned no hits.

**Audited false positives, to allowlist.** None of these files is one of the three `## Reporting Issues` files, so their hydrated bytes equal the upstream bytes and these hashes stay valid after the strip rule. Re-confirm each hash from `.hydrated.json` at work time.

| path | rule_ids | content_sha256 | reason |
|---|---|---|---|
| `skills/cloud/agent-platform-tuning/references/hf_datasets.md` | write-credential-dotfile | `15b5697e8ba55832585e743eb3d68214e456914940693ee0cdb772ce4debb81b` | Markdown blockquote "> restart, losing session state and credentials." false-matched as a shell redirect |
| `skills/cloud/application-integration-authoring/references/cicd-promotion.md` | write-credential-dotfile | `3191b25ad2bbc7b7778ed0515a4ac1ab53192a1ab42e97adfac0f04e150b1ea8` | jq/gcloud output redirect to `/tmp/integration.env.json` (integration config, not a credential dotfile) |
| `skills/cloud/application-integration-authoring/SKILL.md` | write-credential-dotfile | `162a94cc3e224e9d99185afecac417ad235964bcfd86805d333d5256bfa5350d` | Prose step naming the `.runAsServiceAccount` JSON field false-matched as a dotfile write |
| `skills/cloud/developing-genkit-dart/references/agents-sessions.md` | write-credential-dotfile | `f1fe14a25e04e987127bf93be69bb12a0a14fe4b0c628b6c1d772d45335be7b9` | MOOT: the file lives under the excluded `developing-genkit-dart/**` and is NOT allowlisted |
| `skills/cloud/developing-genkit-dart/references/agents-state.md` | dynamic-eval-js | `3bbf989f4f030b68646889abc2117a83fd80bc15eedc894f09c99cd6d90701f9` | MOOT: excluded directory, not allowlisted |
| `skills/cloud/developing-genkit-dart/references/genkit_middleware.md` | dynamic-eval-js | `690fee6a20eb2a03572b247a0b43f50d9f9c88c27a25e2555a7787005be77215` | MOOT: excluded directory, not allowlisted |
| `skills/cloud/google-cloud-solution-telco-dtwin-readiness/references/01_domain_alignment_telco_architecture_and_taxonomies.md` | dynamic-eval-js | `70406f4d351a8924322dd9972aeaf25160daf5ea94e4d73a1f304d540912dafb` | Mermaid node label "User Plane Function (UPF)" false-matched as JS `Function(` |
| `skills/cloud/google-cloud-storage-basics/references/data-management.md` | write-credential-dotfile | `ca36bcf53d58160f4c436e537a78c8e40138c57b04ccf751e16aa3f23aad46da` | Markdown blockquote "> endpoints. HMAC credentials are also not supported" false-matched as a shell redirect |
| `skills/cloud/secops-cases/SKILL.md` | write-credential-dotfile | `40bc575da9115a9f250419b1273b5648d6f2b98ca6a432daf568ad141469c4d5` | Markdown blockquote "> effect. Restart the client with valid credentials" false-matched as a shell redirect |

**Net allowlist after the exclusions: 6 entries.** These are hf_datasets, cicd-promotion, application-integration-authoring/SKILL, telco-dtwin, data-management and secops-cases. Three of the nine false positives sit inside the excluded `developing-genkit-dart/**`, so they are moot. Expected final scan: 1,125 files and 0 un-allowlisted HIGH-RISK. Phase 3.4 re-runs `hydrate --scan` on the final globs to confirm (CTO ruling 9, check 3).

## Success Metrics

- `google-cloud` hydrates and verifies on CLI and bakes in the Concierge image, with 0 un-allowlisted HIGH-RISK findings.
- The weekly sync reports `google-cloud` as `updated` or `unchanged`, or as `blocked` only on an allowlisted file that upstream changed, which is resolved by the ADR-347 amendment's re-audit runbook. Re-check the blocked rate after four syncs (CTO F1).

## Dependencies & Risks

- **Codeload tarball byte instability:** GitHub has regenerated archives before. If the archive hash drifts, every consumer fails closed. The response is a fresh pin, which goes through human review.
- **Upstream churn:** `google/skills` pushes daily. The weekly human-reviewed sync PR will be larger than it is for the other two providers. #14066's scoped-diff gate would help, and it stays out of scope.
- **Allowlist churn:** three of the six allowlisted files took 5 upstream commits in the 30 days before the pin (`secops-cases/SKILL.md` alone took 3). An edited file that still fires HIGH-RISK becomes `blocked` in the weekly sync. The re-audit runbook (Phase 5, item 4) handles it. The work phase files one follow-up issue to change `scan_allowlist` from a whole-file `content_sha256` pin to a pin on the rule plus the matched line, which is an ADR-347 schema change and out of scope here.
- **205-skill discovery noise:** there is no umbrella router. The Step 3 keyword-narrowing instruction covers it today (CTO dissent on ruling 2, CTO F5); add an index only on eval evidence.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This section is filled; keep it filled through edits.
- `scan_allowlist` `content_sha256` must hash the **hydrated, post-strip** bytes. For the 3 modified files that differs from the upstream bytes, so hash from the hydrated pack dir, not from the tarball.
- `check-updates` cannot bootstrap a new provider (it downloads the previous archive by hash), so do not try `--write-lock` to create the entry.
- A whole-text `m`-flag heading regex would also match inside fenced code blocks. The verifier must therefore call the stripper itself (`modified === false`, Guard 1 row 7), never run a raw regex over the file text.
- Do not reintroduce a `STRIP_RULE_TITLES` registry until a second heading-section strip rule lands (CTO ruling 10, dissent).
- Do not clone `stripCloudflareFeedbackSections`. Its line-level URL drops run outside the `!inFence` guard, and the existing `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS` loop is a raw `/im` regex that disagrees with the fence-aware Cloudflare stripper. That is a pre-existing latent divergence, out of scope here. Do not copy it into the new rule.
- Every `scan_allowlist` entry is a standing blocker for automated bumps. `check-updates` hydrates the candidate with `--scan` BEFORE it prunes the allowlist, so an allowlisted file that upstream edits and that still fires HIGH-RISK lands in `report.blocked`. Therefore send true positives and files that churn often to `exclude_globs`, and allowlist only stable false positives (see `## Scan Baseline`).
- Do not widen `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS`. The cloudflare and aws-core packs are unverified for `Reporting Issues` headings, and a generic pattern could fail-close an unrelated provider in the weekly sync.
- `lint-bot-synthetic-completeness.sh` pins a hash of `scheduled-provider-skills-sync.yml`. This plan does not edit that workflow; editing it would trip that lint.

## References & Research

- Prior PRs: #14051 (onboarding, ADR-347), #14060 (aws-core bump, v3.437.1)
- Out-of-scope follow-ups: #14066, #14067
- Deferral: #14084 (MicrosoftDocs/agent-skills)
- Rulings: `knowledge-base/project/specs/feat-one-shot-google-microsoft-providers-pack/decision-challenges.md`
- Upstreams: <https://github.com/google/skills/tree/b1e44180e3f334c1df0124e1eefdba3dc6508ffd>, <https://github.com/MicrosoftDocs/agent-skills/tree/9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3>
