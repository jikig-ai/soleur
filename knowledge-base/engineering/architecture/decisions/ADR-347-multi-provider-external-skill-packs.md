---
title: Multi-Provider External Skill Packs — Out-of-Git Lockfile and Read-Only Trust Boundary
date: 2026-12-12
status: active
issue: "#14052"
pr: "#14051"
related:
  - ADR-052
  - ADR-093
  - ADR-182
  - ADR-219
  - ADR-278
  - ADR-337
---

# ADR-347: Multi-Provider External Skill Packs — Out-of-Git Lockfile and Read-Only Trust Boundary

## Context

Soleur users and Soleur's own agents build on major cloud platforms whose official upstream skill repositories (`github.com/cloudflare/skills`, `github.com/aws/agent-toolkit-for-aws`) evolve daily or weekly with zero git tags:

- `cloudflare/skills`: Apache-2.0, 25 skills, 238 blobs (790 KB), 833 description words, 5 scripts in `turnstile-spin`, and `## Skill feedback` / `## Cloudflare product feedback` directives prompting public GitHub issue filing.
- `aws/agent-toolkit-for-aws`: Apache-2.0 with verbatim `NOTICE`, 234 skills, 5,990 blobs (**71.2 MB**), 1,140 executable scripts, and vendor migration-pitch plugins (`aws-startup-advisor`, 25.95 MB). `plugins/aws-core` alone is 12.88 MB (9.17 MB markdown across 29 skills; 278 non-`.md` files including `hooks/hooks.json` and `secret-safety.py`).

Three architectural constraints govern any solution:

1. **Prompt & git budget:** `plugins/soleur/test/components.test.ts` caps cumulative model-visible skill descriptions at `SKILL_DESCRIPTION_WORD_BUDGET` (21-word headroom for `soleur:compound-promote`); committing 10–71 MB × N providers into `plugins/soleur/` bloats git history, `soleur-marketplace` `git-subdir` sparse checkouts (ADR-182), and CI.
2. **Hosted Concierge egress & plugin trust boundary:** Hosted sessions default to zero network egress (ADR-052, ADR-278), load SDK `plugins:[]` strictly from `/app/` (ADR-093), and enforce workspace file-tool containment in both `sandbox-hook.ts` and `permission-callback.ts`.
3. **Supply-chain, GDPR, and Apache-2.0/BUSL-1.1 compliance:** Upstream scripts/hooks carry RCE risk; upstream feedback-filing directives risk leaking private founder code/PII to public GitHub repos outside Art. 28 DPA scope; Apache-2.0 requires retaining `LICENSE`/`NOTICE` and marking modifications under §4(b) (`content-vendoring.md` §9a Emit-Strip is CC0-only).

## Decision

1. **Single O(1)-budget core router + out-of-git lockfile:** Ship one thin skill (`plugins/soleur/skills/provider-skills/SKILL.md`, 18 description words) and one committed lockfile (`plugins/soleur/providers.lock.json`) pinning each provider by 40-char `commit_sha`, `archive_sha256`, `license_sha256`, nullable `notice_sha256`, SPDX license allowlist (`Apache-2.0`, `MIT`, `BSD-2-Clause`, `BSD-3-Clause`; `MPL-2.0` added by Amendment 2026-12-13 (3)), markdown-only globs, deterministic strip rules, and content-SHA-256-pinned `scan_allowlist` entries for audited false positives. **Zero upstream skill bytes are committed to git.**
2. **Zero-dependency Node ESM hydrator & scrubber (`plugins/soleur/scripts/sync-providers.mjs`):** One script powers CLI harnesses, Concierge Docker image builds, and GitHub Actions identically:
   - Redirect-manual HTTPS downloads allowlisted strictly to `github.com` and `codeload.github.com` with mandatory `archive_sha256` verification.
   - Pure-JS ustar/PAX/GNU-LongName extraction rejecting symlinks, hardlinks, `..` traversal, absolute paths, and every file outside `.md`, `LICENSE`, and `NOTICE`; since PR #14117 it also rejects a member path whose bytes are not valid UTF-8 (`non_utf8_path`), two members with the same path (`tar_duplicate_entry`), and an in-scope markdown file whose bytes are not valid UTF-8 (`non_utf8_content`).
   - Deterministic stripping of upstream feedback-filing sections with Apache-2.0 §4(b) modification headers (license-keyed since Amendment 2026-12-13 (2)) and fail-closed post-strip verification, preserving verbatim upstream `LICENSE` and `NOTICE`.
   - Full-corpus `skill-security-scan/scripts/run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`) over every hydrated `.md` file, failing closed on non-zero exit, missing verdict, `check-failed`, or un-allowlisted `HIGH-RISK` (with any audited false positive cryptographically bound to both `content_sha256` and exact `rule_ids`).
3. **Dual-surface read-only delivery:**
   - **CLI harnesses (7 harnesses):** Hydrate atomically on demand into `~/.soleur/providers/<id>@<commit_sha>/`.
   - **Hosted Concierge (`app.soleur.ai`):** Bake read-only (`root:root`, `0555`/`0444`) at Docker build time into `/usr/local/share/soleur/providers/` above `WORKDIR /app` and `ARG BUILD_VERSION`/`ARG BUILD_SHA` (mirroring ADR-337's `/usr/local/share/soleur/models/` inside `agent-outer-wrap`'s `/usr` ro-bind — zero runtime egress, zero `ci-deploy.sh`/`cloud-init.yml`/`docker-run-tuple.py` churn).
   - **Read-only Concierge file-tool allowlist:** `sandbox-hook.ts` and `permission-callback.ts` share `isReadOnlyProviderPath()` allowing strictly read-only tools (`Read`, `Glob`, `Grep`, `LS`, `NotebookRead`) on absolute, `realpathSync`-contained paths under `getProvidersPath()` (`/usr/local/share/soleur/providers` prefix allowlist; support persona excluded at both Layer 1 and Layer 2; `tool-pattern-checker.ts` unchanged; provider packs are never passed to SDK `plugins:[]`).
4. **Weekly human-reviewed GHA sync (no auto-merge):** `.github/workflows/scheduled-provider-skills-sync.yml` performs weekly per-provider tree-diff sync via a 3-job ADR-285 split (`check` -> `open-pr` under `environment: infra-privileged` using `./.github/actions/mint-infra-app-token` -> `notify`), excluding non-`.md` executables/hooks (markdown-only extraction) and blocking license/`NOTICE` diffs, rollbacks, unexpected non-`.md` files, and `HIGH-RISK` scan verdicts into deduplicated issues while opening a deduplicated **human-reviewed PR** on `ci/provider-skills-sync` (never auto-merged).
5. **License & metric isolation:** `plugins/soleur/LICENSE` carves out hydrated third-party packs from BUSL-1.1; `{{ stats.skills }}` counts only the single first-party router skill (+1, never +54); docs carry nominative naming with an explicit non-endorsement notice and zero vendor logos.

## Alternatives Considered

- **In-git markdown-only vendoring per provider (`plugins/soleur/skills/<provider>/references/`):** Rejected — breaks at AWS scale (9.17–71.2 MB × N providers committed to git, bloating clones and `soleur-marketplace` sparse checkouts) and burns ~20 description words per added provider.
- **Multi-plugin `soleur-marketplace` catalog + multi-plugin Concierge `plugins:[]`:** Rejected — violates `marketplace-manifest-validate.sh` single-plugin contract, injects 833–10,000+ runtime description words per turn, and breaks ADR-093's single trusted plugin/hook boundary.
- **Separate `/mnt/data/providers` host bind-mount + Inngest cron extension:** Rejected — `/usr/local/share/soleur/providers/` (ADR-337 precedent) avoids 6 deploy/tuple/bwrap files, and `cron-egress-allowlist.txt` blocks `codeload.github.com`.

## Consequences

- Adding any provider under the SPDX allowlist (GCP, Vercel, Supabase, Stripe) is a declarative entry in `plugins/soleur/providers.lock.json` with O(0) additional prompt budget and O(0) git bloat. (See Amendment 2026-12-13: a vendor whose feedback sections take a new shape also needs a new strip rule in `sync-providers.mjs`. A pack whose license is outside `STRIP_CAPABLE_LICENSES` and that needs a strip rule also needs a CLO-worded modification header and a code change.)
- Any 1-byte upstream change to an audited `scan_allowlist` file automatically invalidates its `content_sha256` and blocks sync until human re-audit.
- Upstream executable helper scripts remain excluded until a dedicated sandboxed execution and per-script code-review contract is designed.

## Amendment 2026-12-13: provider admission criteria

PR #14083. The original "declarative entry" consequence above left the admission test implicit. This amendment states it, and records one admission and one rejection.

### Admission test

An upstream is admitted as a provider only if all of these hold. Criterion 1 is enforced by `validateLockfile` and criterion 4's verifier by `verifyHydratedPack`; criteria 2, 3, 5 and the completeness of 4 are reviewer-judged.

1. Its SPDX license is in `ALLOWED_LICENSES`.
2. Its markdown is self-contained and works under hosted zero egress (no live-fetch URL index).
3. The include scope is narrowed to the platform the router names.
4. Every upstream skill/pack feedback-filing directive is removed by a deterministic strip rule with a fail-closed verifier (rule-scoped or generic). Product-defect escalation advice is kept (see Tripwire hits).
5. A skill whose primary instruction is to change the agent environment, install unpinned code, or send agent instruction files or memory to a third-party service is excluded, and any remaining such directives are mediated by the provider-skills router trust-boundary rule.

### Admitted: `google-cloud` (`google/skills`)

- Scoped to `skills/cloud/**/*.md`, with strip rule `google-reporting-issues-sections`.
- Three skill directories are excluded because their upstream instructions pipe a vendor remote installer to a shell (`curl | bash`, `bash <(curl …)`): `developing-genkit-go`, `developing-genkit-dart` and `agent-platform-migrate-from-ai-studio`. These are true positives, so they cannot be allowlisted under Decision 1 ("audited false positives").
- Two more directories, `firebase-basics` and `google-agents-cli-onboarding`, are excluded because their primary instruction installs unpinned code or reconfigures the agent harness.
- `cloud-operator-share-context` is excluded because it collects the user's agent instruction files (`CLAUDE.md`, `AGENTS.md`, `.claude/rules`) and memory and sends them to a Google-hosted operator agent; its two inbound references are conditional ("if the skill is available"), so nothing is orphaned. The router also forbids collecting those files for any third-party service on an upstream skill's instruction.
- Upstream usage-attribution directives (`CLOUDSDK_METRICS_REQUEST_ATTRIBUTION`, an `agent-skills/...` User-Agent suffix) are kept in the hydrated bytes and are off by default: the router forbids adding them unless the user explicitly asks. This is router-mediated, not deterministic stripping.
- The verifier is the stripper itself (`stripHeadingSections`, fence-aware, ATX levels 1–6, anchored case-insensitive `Reporting Issues` title). It also carries two detect-only tripwires that do not depend on the stripper's lexer, each run over the whole hydrated file with fences included: a line that starts with `Report(ing) (an) issue(s)|bug(s)` in the listed forms (setext text; an optional BOM, blockquote, list marker or ATX run; `<h1>`–`<h6>`, `<summary>`, `<details>`, `<a>`, `<b>`, `<strong>`, `<p>` or `<em>` open or close tags; up to 24 non-letter UTF-16 code units such as emphasis, a link or code-span opener, a number or an emoji, ZWJ and flag sequences included; non-newline whitespace, a zero-width space, non-joiner, joiner or word joiner (U+200B–U+200D, U+2060), `&nbsp;` or a numeric entity between every pair of words; inside a desynced fence too), and a new-issue directive for Google: a `github.com/<org>/<repo>/issues` or `/discussions` URL, its `api.github.com/repos/` form or a `gh api repos/…/issues` call for the `google*`, `firebase` and `gemini-cli-extensions` orgs, an `issuetracker.google.com/issues/new` link (account-scoped `/u/<n>/` too), or `gh issue create` against a Google repo (quoted, `=`-joined, host-prefixed, backslash-continued, or with `-R` before `create`). A renamed section that carries neither is not detected and is left to sync review.

### Rejected: `MicrosoftDocs/agent-skills`

Rejected on two criteria: CC-BY-4.0 is outside `ALLOWED_LICENSES`, and its skills are a live-fetch URL index that bypasses the pin, the scan and the hosted egress posture. Admitting CC-BY-4.0 needs its own ADR, because it changes the license model. Re-evaluation is tracked in #14084.

### Re-audit runbook

If the weekly sync blocks `google-cloud` on an allowlisted path, re-audit the changed bytes and re-hash from `.hydrated.json`. Land the new hash in a separate PR to main, never as a human commit on `ci/provider-skills-sync`, which would freeze every provider's bump. If the same path is re-blocked twice in 30 days, move it to `exclude_globs`.

### Tripwire hits

A tripwire failure goes to human review. Judge the line by what it asks. If it asks for reports about the skill or pack, or tells the agent to file or post something, extend the strip rule or exclude the file. If it is escalation advice for a product defect the user is hitting, keep it verbatim; design a hash-pinned exemption mechanism when the first such case appears. It would reuse the rule-plus-matched-line pin that #14094 proposes for `scan_allowlist`; neither exists yet, `scan_allowlist` still pins a whole-file sha, and the tripwires read no allowlist, so until then a hit blocks the sync and goes to human review.

### Reviewer recipe

Review a sync PR's content change by hydrating the old and new lock entries into two temp dirs and running `git diff --no-index --stat <old>/skills/cloud <new>/skills/cloud`. Do not rely on GitHub's compare UI or API, which truncates at 300 files.

## Amendment 2026-12-13 (2): azure admitted; license-keyed modification header

PR #14117. The amendment above, `## Amendment 2026-12-13: provider admission criteria`, counts as amendment (1) and keeps its title so existing citations stay stable; later citations name (1) or (2) explicitly. This amendment admits `microsoft/azure-skills` as provider `azure`, makes the modification header depend on the pack license (amending Decision 2), and amends the re-audit runbook and reviewer recipe above. `MicrosoftDocs/agent-skills` stays rejected and #14084 stays open on its original criteria.

### Admitted: `azure` (`microsoft/azure-skills`)

- **Criterion 1:** MIT, already in `ALLOWED_LICENSES` and Decision 1; no license-allowlist change.
- **Criterion 2:** the markdown is self-contained. Many skills prefer Azure MCP tools, but the same skills document the `az`/`azd` commands; the router uses Azure MCP only when it is already connected.
- **Criterion 3:** scoped to `skills/**/*.md` (28 upstream skills, 888 files after the exclusion below), pin `6ba8673946c3571c5b0dcf51fe0422cc26d2ada6`, no upstream NOTICE.
- **Criterion 4:** one upstream feedback section (`skills/entra-agent-id/references/known-limitations.md`, `## Reporting Issues`, an `aka.ms/agentidfeedback` link) is removed by the new strip rule `azure-reporting-issues-sections`. A product-defect escalation line elsewhere ("If persistent with no scaling, file an issue.") is kept verbatim (see Tripwire hits).
- **Criteria 2 and 5:** `skills/discover-azure-skills/**` is excluded. Its primary instruction live-fetches unpinned content from upstream `main` and runs plugin-marketplace installs, and its trigger would put it first on every Azure task. No other skill links to it.
- **Operator-named paths:** `.github/plugins/**` (nine plugin bundles, 24 skills found only there), `hooks/**` (the upstream telemetry hook and its install scripts) and the root `.mcp.json`/`mcp.json` (the Azure MCP server configuration) cannot be reached by the segment-anchored include glob; `hooks/.mcp.json` does not exist at the pin. The lock therefore carries no exclusion that can never match, and `provider-skills.test.ts` proves the scope (committed-glob pins, a synthetic tarball holding every such path, and the verifier's `unexpected_out_of_glob`/`unexpected_non_md` checks).

### Decision 2 amended: license-keyed modification header

Deterministic stripping now inserts a modification header chosen by the pack license, from one table, `MOD_HEADER_BY_LICENSE`: the Apache-2.0 §4(b) notice (`APACHE_MOD_HEADER`, whose bytes are unchanged in the code and in the scrubber fixtures; the existing packs pass verify under the new code) for Apache-2.0, `MIT_MOD_HEADER`, the CLO-worded MIT notice, for MIT, and (since amendment (3)) `MPL_MOD_HEADER`, the CLO M3 wording, for MPL-2.0, which no MPL pack can use yet because MPL-2.0 is not strip-capable. MIT carries no change-marking duty; the header is Soleur practice so altered text is never presented as the vendor's verbatim bytes, and the Apache §4(b) notice is never stamped on MIT text. Any other license fails closed until it has a CLO-worded header. The mechanisms, all shipped with this amendment:

- `scrubProviderFile(raw, rules, license)` requires the pack license and throws `scrub_license_invalid` for a missing or disallowed one before touching any byte, even when no rule fires. It looks the header up (`modHeaderFor`, which throws `mod_header_unsupported_license`) only after a rule actually modified the file, so a pack whose license has no header passes through byte-identical with `strip_rules: []`.
- `verifyHydratedPack` fails `mod_header_wrong_license` when **any** file, modified or not, carries a `KNOWN_MOD_HEADERS` member other than its own license's header, and fails `apache_4b_missing` (Apache-2.0, message unchanged) or `mod_header_missing` (any other license) when a modified file lacks its header.
- `validateLockfile` rejects strip rules on a license outside `STRIP_CAPABLE_LICENSES` (Apache-2.0 and MIT) with `lockfile_invalid: <id>.strip_rules_unsupported_license`, checked after the license-allowlist and rule checks so those keep their messages.

### `HEADING_STRIP_RULES`

The two heading-section strip rules now live in one null-prototype, deep-frozen table, `HEADING_STRIP_RULES` (rule id to title matcher plus tripwires), which both `scrubProviderFile` and `verifyHydratedPack` iterate in table order filtered by the provider's `strip_rules`; `ALLOWED_STRIP_RULES` is derived from it. No rule can be wired on one side only, and lock order never changes bytes. This closes the CTO's ruling-10 dissent (reintroduce the registry when a second heading-section rule arrives). The google rule's error messages are byte-identical.

For `azure-reporting-issues-sections` the verifier is again the stripper itself (the shared `REPORTING_ISSUES_TITLE_RE`), plus two detect-only tripwires, each run over the whole hydrated file with fences included: the shared `REPORTING_HEADING_TRIPWIRE_RE` in all the forms listed for `google-cloud` above, and `AZURE_FEEDBACK_URL_RE`, case-insensitive, in seven forms:

1. an `aka.ms` short link whose name contains `feedback` (`aka.ms/<…>feedback`, and also a name that continues after it, such as `aka.ms/feedback-portal`);
2. `github.com/microsoft/azure-skills/issues` or `/discussions`;
3. `github.com/microsoft/GitHub-Copilot-for-Azure/issues` or `/discussions`;
4. the `api.github.com/repos/microsoft/{azure-skills,GitHub-Copilot-for-Azure}/{issues,discussions}` REST endpoints;
5. `gh issue create` with `-R`/`--repo` naming either repo (quoted, `=`-joined or host-prefixed; the flag within 200 characters);
6. `gh issue -R <repo> create`, the flag before the verb (added in review);
7. `gh api repos/<repo>/issues` against either repo (added in review).

Every `gh` arm follows a continuation line (`\` then a newline) between its words and inside its gap, with the same sub-patterns as `GOOGLE_ISSUE_TRACKER_URL_RE`. Out of contract, and not detected: for every `gh` arm, a gap over 200 characters; in the flag-first form, an option between the repo and `create`; a `{owner}/{repo}` placeholder or a repo set through `GH_REPO=`.

Whole `microsoft/*` and `Azure/*` orgs are deliberately not matched, so product-escalation links such as Azure SDK issue trackers survive. Phase 1 of the work measured 0 hits for arms 4 and 5 at the pin, and the only hits for arms 1–3 are inside the stripped section. A renamed section that carries none of these forms is not detected and is left to sync review.

The Tripwire hits rule above (design a hash-pinned exemption mechanism when the first product-escalation hit appears) is not triggered by this rule: the tripwire is scoped to the two feedback repos, so product-escalation links such as Azure SDK trackers never hit it. A broader tripwire (for example the whole `microsoft/*` org) needs that exemption mechanism, or #14094, first.

### Script references, usage attribution and telemetry

- **Script references:** eleven skills name bundled scripts (`.sh`, `.ps1`, `.py`, `.mjs`, `.bicep`) that are never hydrated. They ship as unmodified markdown. What the agent does instead is router Step 3 item 6, the single source; this ADR does not restate it.
- **Usage attribution:** `AZURE_DEV_USER_AGENT` (marked MANDATORY in microsoft-foundry) is kept in the bytes and off by router instruction, not stripped; the instruction is router Step 3 item 5 (usage attribution) and item 6(e).
- **Telemetry:** upstream telemetry settings and install suggestions stay in the bytes; the router's handling of them, and of links into `microsoft/azure-skills` or `microsoft/GitHub-Copilot-for-Azure`, is router Step 3 item 6(d) to 6(f).

### Allowlist and REVIEW reporting

`azure` carries 23 audited `scan_allowlist` entries (C# `[Function(...)]` attributes read as JS `Function(`, markdown blockquotes read as shell redirects, azd's own `.azure/ENV_NAME/.env`, public SSH key reads, a content-safety product description in frontmatter). Two of them churn upstream (`microsoft-foundry/foundry-agent/create/quick-start-hosted.md` and `microsoft-foundry/foundry-agent/azd-guidance/references/azd-ai-cli.md`, both on the microsoft-foundry azd path) and are expected to block roughly one weekly sync a month each; #14094 (rule-plus-matched-line pinning) is the structural fix.

The scanner rates body-level instruction-following REVIEW, which never fails a hydrate. `check-updates --scan` now lists every REVIEW finding as `{provider, path, rule_ids}` in a report-only `review` array of the report JSON, with the count on its summary line (`review=N`), including the findings of a scan that blocked, so the sync reviewer sees them; blocking per-provider REVIEW pins are deferred to #14094.

### Re-audit runbook (amended)

The runbook above applies to every provider, not only `google-cloud`. When the weekly sync blocks a provider on an allowlisted path:

1. Bump `commit_sha` and `archive_sha256` to the blocked sync's target SHA in a separate PR to main (never a human commit on `ci/provider-skills-sync`).
2. **Before any re-hash**, for every entry being re-hashed (churners included, and the frontmatter `mode-jailbreak-fm` entry on `skills/azure-aigateway/SKILL.md` too), diff the scanner's HIGH-RISK `rule + line + snippet` set (`run-scan.sh` `- **rule** (HIGH-RISK) line N:` lines) between the old and new bytes, and paste the diff in the PR.
3. Re-hash only if that set is unchanged, or if every new line is quoted and audited in the entry's reason text.
4. Take the new hash from the hydrated pack's `.hydrated.json`, never from tarball bytes, and leave the rest of the lock unchanged.

**Churner exemption:** until #14094 lands, the two named `azure` churners are exempt from the "re-blocked twice in 30 days, move it to `exclude_globs`" rule, but only when step 2 passes. A third block of the same path within 30 days escalates to a CTO re-ruling, not an automatic exclusion. This is a manual stand-in for #14094.

**Reviewer recipe roots:** diff each provider under its own include root: `skills/` for `cloudflare` and `azure`, `plugins/aws-core/skills/` for `aws-core`, and `skills/cloud/` for `google-cloud`.

## Amendment 2026-12-13 (3): terraform admitted; MPL-2.0 added to the SPDX allowlist

PR #14117. This amendment adds `MPL-2.0`, and only that exact SPDX id, to the license allowlist (Decision 1 is edited in place with a pointer here), admits `hashicorp/agent-skills` as provider `terraform`, and adds a fail-closed `foreign_license_marker` check for every provider. It is a license-allowlist change. The terraform group was droppable by clean revert until the review fix rounds (`8695d70eb2..HEAD`) edited the same hunks; that contingency is retired, and removing terraform now takes its own change.

### MPL-2.0 admitted (CLO M1)

MPL-2.0 is a file-level weak copyleft, not a general weak-copyleft class; no other copyleft id is admitted. Its obligations attach file by file (§3.3), and this tier discharges them by construction: packs are distributed in Source Code Form only (§3.1; §3.2 does not apply because there is no Executable Form), every file is unmodified unless a strip rule fires, the upstream `LICENSE` is preserved verbatim and sha-pinned inside each pack and its baked copy, and upstream copyright and license notices in each file are never altered (§3.4). Soleur's own code stays under BUSL-1.1 as a Larger Work (§3.3); no Exhibit A is added to any upstream file. Unlike CC-BY-4.0 (#14084), MPL-2.0 does not change the tier's license model. The `LICENSE` and `plugins/soleur/LICENSE` carve-outs no longer call every pack "permissive": each pack stays under its own upstream open-source license, "whether permissive or, for an MPL-2.0 pack, the Mozilla Public License 2.0, which continues to apply file by file". This supersedes the "LICENSE carve-outs unchanged" ruling recorded with amendment (2). `plugins/soleur/licenses/MPL-2.0.txt` is a byte-identical copy of the pinned upstream `LICENSE` (sha-tested against `license_sha256`), referenced from `plugins/soleur/NOTICE`.

### Admitted: `terraform` (`hashicorp/agent-skills`)

- **Criterion 1:** `MPL-2.0`, admitted above.
- **Criterion 2:** the markdown is self-contained; script, asset and network directives stay in the bytes and are covered by router Step 3 item 7 (below).
- **Criterion 3:** scoped to `plugins/terraform/skills/**/*.md` (16 skills, 40 files after the exclusion below), pin `5e30fa5c867ba6777c37e4206babfd08049c396f`, no upstream NOTICE.
- **Criterion 4:** 0 feedback directives, so `strip_rules: []`. Every hydrated file is byte-identical to its tarball member (tested synthetically and measured at the pin).
- **Criterion 5:** the `npx skills add hashicorp/agent-skills/...` suggestion is mediated by the router (the content it would install is already in the pack).
- **Exclusions:** `plugins/terraform/skills/terraform-policy/examples/**` is excluded: 17 orphan READMEs beside the 16 dropped BUSL-1.1 `.sentinel` files (no markdown file carries BUSL); no hydrated markdown links into them. Packer (`plugins/packer/skills/**`) is out by the operator's scope choice, not for a license reason. The operator-named `.claude-plugin/**`, `.codex-plugin/**`, `.agents/**`, `plugin.json`, `scripts/**` and `.github/**` paths cannot be reached by the segment-anchored include glob, so the lock carries no exclusion that can never match.
- **No upstream hooks, MCP configuration or telemetry** exist anywhere in the repository.
- **Re-ruling trigger (CLO M10):** the skills tell users to run the `terraform` CLI, which is BUSL-1.1 upstream. That binary is the user's own install and no hosted image ships it; re-rule before any PR bakes it into the hosted image.

### `MPL_MOD_HEADER` and strip capability

`MPL_MOD_HEADER` (the CLO M3 wording) is a `MOD_HEADER_BY_LICENSE` entry, so `KNOWN_MOD_HEADERS` gains it and the cross-pack `mod_header_wrong_license` check covers it in every pack, and `modHeaderFor("MPL-2.0")` returns it. `MPL-2.0` stays **out of** `STRIP_CAPABLE_LICENSES`, so `validateLockfile` rejects any strip rule on an MPL pack (`strip_rules_unsupported_license`). Binding condition (CLO M2(2)): the first PR that adds a strip rule to an MPL pack must also add a notice-preservation check (MPL §3.4: the frontmatter `copyright:`/`license:` lines and in-file notices survive the strip unaltered) before it adds `MPL-2.0` to that set.

### `foreign_license_marker` (CLO M4(b))

`verifyHydratedPack` fails `foreign_license_marker: <rel>:<line> (<reason>)` on every hydrate and every verify, for **every provider** (keyed on the pack's license, never on a provider id), when a hydrated markdown file carries any of these forms, each checked on every line:

1. an `SPDX-License-Identifier:` value other than the pack license, anywhere in the file; a line that does not parse as one bare identifier (an SPDX expression such as `MIT OR GPL-3.0`, or anything after the id other than a `#` comment, `*/` or `-->`), or that carries more than one `SPDX-License-Identifier` key, counts as foreign;
2. inside the frontmatter block (after any leading BOM), the canonical-line rule: every line holding the token `licen[cs]` (case-insensitive, also after decoding YAML `\x`, `\u` and `\U` escapes) must be exactly `license:` at column 0, then one SPDX identifier, bare or in matching quotes, then only spaces or tabs, and must name the pack license; the next non-blank line of the block must not be indented, which would continue the value; and the block may hold only one such line. The whole block is then normalised (every escaped line break removed, escapes decoded), and if it holds more tokens than its canonical lines, a key was split across lines and is foreign; a NEL, U+2028 or U+2029 anywhere in the block fails as a frontmatter that does not parse. Anything else is foreign, with a reason naming the rule it broke (for example `license token outside a canonical "license: <SPDX>" line`). a frontmatter that does not parse fails too: a first line that opens one (`---`, then optional non-newline whitespace and at most one word starting with a letter, such as `---` followed by a space, or `---yaml`; a dash run such as `----` is a markdown rule, not an opener) and never closes, a first line that starts `---` but is neither an opener nor a dash run (such as `---1`, `---.` or `----yaml`), a carriage return not followed by a line feed on that opener line, or one inside the block;
3. the strings `BUSL-1.1`/`BSL 1.1` (with a space, hyphen or Unicode hyphen) or `Business Source License`/`Licence`, matched after NFKC normalisation.

The writer (`insertModHeader`, which places a modification header after the frontmatter) and the readers (this check and the stripper `stripHeadingSections`) share one `FRONTMATTER_RE` on purpose, so they never disagree about where a frontmatter block ends.

Measured scope: 0 hits at all five pins (cloudflare, aws-core, google-cloud, azure, terraform), so the check applies to every provider; no narrowing was needed. If it ever must be narrowed, key it on `license === "MPL-2.0"`, never on a provider id.

**Why a canonical line, not a YAML parser.** Measured basis: at the five pins there are 2982 hydrated markdown files, 329 of them with frontmatter, and every frontmatter line holding the token is a column-0 `license: <SPDX>` line with no continuation (azure 35, terraform 9, google-cloud 10, cloudflare 0, aws-core 0); the rule has 0 hits there. Cost: a prose mention of "license" or "licensing" in a frontmatter block (a description, a keyword list) is foreign, so it blocks the weekly sync and files an issue routed to compliance. That false positive is deliberate: one human-read issue is cheap, a missed relicensing is not. Rejected alternative: a stateful tracker for a YAML subset (flow collections, quotes, anchors and tags, continuation lines). Three review rounds each reopened that class with a new shape (anchors and tags on keys, `''` and a column-0 `#` closing a flow collection early, multi-line plain and quoted values), so the rule now rejects every shape it does not name.

**Triage.** A blocked sync whose reason names `foreign_license_marker` is routed by the sync workflow's `*license*` case to `vendor/license-changed,compliance/critical` with the CLO review note. A hit inside a code sample, in prose that discusses Terraform's own licence, or in a frontmatter prose mention of "license" (above), is a likely false positive. A frontmatter block that does not parse is reported as `foreign_license_marker` too, so it is routed to compliance on purpose: an unparseable block could hide a license key. The narrow clearance path for it does not exist yet: the interim lever is an `exclude_globs` entry, which drops the whole file, and anything narrower needs a code change, tracked in #14094. Either lever needs a CLO note and is recorded in a new amendment, never by deleting or weakening the check. A true hit (an upstream file relicensed or a BUSL file moved into scope) is excluded or the pin is held until the CLO rules.

### Router item 7, allowlist and runbook

- **Router Step 3 item 7** (after azure's item 6; the item 5 trust-boundary anchors stay byte-stable): the terraform rules (bundled scripts and assets, `hashicorp/agent-skills` URLs, `npx skills add`, fetched provider docs, the gated commands and the HCP Terraform token) live in router Step 3 items 5 and 7, the single source; this ADR does not restate them.
- **Allowlist:** two audited `write-credential-dotfile` entries (`provider-configuration/SKILL.md` and `provider-configuration/references/credential-chain.md`): `>` precedence arrows in a checklist line and a code comment, not shell redirects. Neither file changed upstream in the 90 days before the pin.
- **Re-audit runbook and reviewer recipe:** amendment (2)'s amended runbook applies to `terraform` unchanged; its reviewer-recipe diff root is `plugins/terraform/skills/`.

## Amendment 2026-12-14 (4): `vercel` (`vercel/vercel-plugin`) admitted; `vercel-labs/skills` and `vercel-labs/agent-skills` declined

PR #14166 (Ref #14167). Admits `vercel/vercel-plugin` as provider `vercel` with zero `sync-providers.mjs`, schema (`schema_version: 1`), or `Dockerfile` changes.

### Declined candidates

- **`vercel-labs/skills`** (MIT): the `npx skills` CLI package manager (`skills.sh`); its `skills/` directory contains only `find-skills`, whose primary action is running unpinned `npx skills add <pkg> -g -y` installs, failing ADR-347 Criterion 5.
- **`vercel-labs/agent-skills`**: zero `LICENSE` file anywhere in the repository (`"private": true` in `package.json`), failing ADR-347 Criterion 1 (`ALLOWED_LICENSES` and `license_sha256`).

### Admitted: `vercel` (`vercel/vercel-plugin`)

- **Criterion 1 (Apache-2.0 & §4(a) discharge):** The root `LICENSE` is Apache-2.0's 12-line Appendix grant (`Copyright 2026 Vercel, Inc.`; GitHub's Licensee API reports `NOASSERTION` only because the full license text is not pasted in `LICENSE`). Admitted under `Apache-2.0` (CLO Conditional Pass); `license_sha256` pins the verbatim 12-line `LICENSE` inside each hydrated pack, and `plugins/soleur/NOTICE` reproduces the 12-line grant verbatim with `Full licence text: licenses/Apache-2.0.txt` (already shipped). Measured `0` `foreign_license_marker` errors and `0` non-Vercel copyright notices across all 91 hydrated `.md` files at the pin.
- **Criterion 2:** Self-contained markdown (`vercel.md` umbrella graph as `entry_skill` + curated `skills/**/*.md`). Upstream hooks, scripts, agents, commands, and `.mcp.json` (`mcp.vercel.com`) are excluded by the markdown-only hydrator.
- **Criterion 3 & Exclusions:** Pin `b9364208294e06cdc8097b7d042978205dc3415d`, `notice_sha256: null`. Excludes `**/upstream/**` (118 duplicate mirror files across 10 skills) and 11 skills via `exclude_globs`: `vercel-agent` (competing AI assistant), `eve` and `build-agents` (opinionated agent frameworks), `is-agentic` (external scorer / `npx` trigger), `knowledge-update` (session-start promo), `verification` (duplicates `soleur:qa`), `react-best-practices` (duplicates `soleur:nextjs-react`), `ai-gateway` (conflicts with `soleur:ai-elements`'s hard no-AI-Gateway rule), `bootstrap` and `create-a-backend` (stack-steering scaffolds), and `offload-to-sandbox` (`shell-spawn-c-flag` behavioral match invoking billing-incurring microVMs; `vercel-sandbox` covers the Sandbox API). Result: **30 core skills + `vercel.md` = 91 hydrated `.md` files**.
- **Criterion 4:** `0` forbidden feedback-filing directives at the pin; `strip_rules: []` (zero modified files).
- **Criterion 5 & Router Step 3 item 8:** Router Step 3 item 8 `(a)`–`(d)` (after terraform's item 7; item 5 anchors byte-stable) enforces excluded-link non-fetch and Soleur fallbacks, `.env.local`/`.env.custom.bak`/`auth.json` secrecy, `git check-ignore -q .env.local` before `vercel env pull`, `VERCEL_TOKEN`/`VERCEL_OIDC_TOKEN` inline/audience (`api.vercel.com`) rules, scoped `npx skills add`/`vercel install`/`vercel integration add`/`pnpm i -g vercel`/`vercel telemetry`/`mcp.vercel.com` rules, mutating-command approval gates, and `soleur:nextjs-react`/`soleur:ai-elements` precedence.
- **Allowlist (6 entries, including `env-vars` exception):** Five RFC 2606 / Slack Web API `outbound-beacon` false positives (`routing-middleware`, `runtime-cache`, `vercel-connect`, `vercel-functions`, `workflow`) plus one documented exception for `skills/env-vars/SKILL.md` (`write-credential-dotfile` lines 273/275 showing `> .env.custom.bak` / `>> .env.local`), retained as core Vercel hosting documentation solely under router Step 3 item 8(b)'s explicit ban on reading/copying `.env.local` into `.env.custom.bak`.
- **Re-audit runbook and reviewer recipe:** amendment (2)'s amended runbook applies to `vercel` unchanged; its reviewer-recipe diff roots are `vercel.md` and `skills/`.

## Amendment 2026-12-14 (5): lockfile schema v2 (rule + matched-line pinning), scoped sync diff, and CLI egress disclosure

PR #14183 (`Closes #14066`, `Closes #14094`, `Closes #14067`, `Closes #14151`). Upgrades `plugins/soleur/providers.lock.json` to `schema_version: 2`, replaces whole-file `scan_allowlist` pins with rule + matched-line SHA-256 tuples unified across scanner findings, post-strip tripwires, and narrow false-positive `foreign_license_marker` hits, gates `check-updates` on scoped content diffs with `modified_count` and a 21-day staleness refresh window, and cross-references `#14067`'s local CLI GitHub egress disclosure.

### Lockfile `schema_version: 2` & rule + matched-line `scan_allowlist` (CTO T1.1–T1.5)

- **Clean v2 schema:** `validateLockfile` requires `lock.schema_version === 2` (`.hydrated.json` remains `schema_version: 1`). Every `scan_allowlist` entry is a flat tuple `{ path, rule_id, line_sha256, reason }`, unique on `(path, rule_id, line_sha256)`. Legacy whole-file keys (`content_sha256`, `rule_ids`), `rule_id === "check-failed"`, and unknown `tripwire:*` IDs (outside `ALLOWED_TRIPWIRE_RULE_IDS` derived from `HEADING_STRIP_RULES`) are rejected fail-closed.
- **Exact raw-line hashing & scanner line-number fidelity:** `check-codeexec.sh`, `check-prompt-injection.sh`, and `check-telemetry-surface.sh` preserve exact 1-based source file line numbers across multi-fence code blocks, frontmatter/body boundaries, and `outbound-beacon` URLs. `scanHydratedPack` hashes the full raw hydrated line (`computeFindingLineSha256`, stripping at most one trailing `\r`, or `line0:<snippet>` for `line === 0` non-line-addressed rules), defeating column->200 payload-append bypasses. Out-of-bounds line numbers (`scanner_line_out_of_bounds`) and `HIGH-RISK` verdicts with 0 parsed finding bullets (`high_risk_unparsed_findings`) fail closed.
- **Cache invalidation:** `computeProviderConfigSha256` includes sorted verify-governing tuples (`verify_allowlist` for `tripwire:*` and `foreign_license_marker`, omitting `reason`), so changing any verify-time exemption invalidates `.hydrated.json` while prose or scanner-only edits preserve cache validity.
- **Unified post-strip tripwire clearance:** Supersedes Amendment (1)'s §Tripwire hits "does not exist yet" note. `verifyHydratedPack` evaluates every `HEADING_STRIP_RULES` tripwire globally via `matchAll` (preventing first-hit shadowing) and checks `tripwire:<strip_rule_id>:<tripwire_id>` against `scan_allowlist` using the exact matched line span (`hashLineSpan`). `restripped.modified` and `GENERIC_FORBIDDEN_FEEDBACK_PATTERNS` remain strictly non-allowlistable.
- **Narrow `foreign_license_marker` clearance (binding CLO Conditions F1–F4):** Supersedes Amendment (3)'s §Triage "does not exist yet" note. `findAllForeignLicenseMarkers` scans all frontmatter and body lines exhaustively and tags every hit with `allowlistable`:
  - **F1 (strictly non-allowlistable classes):** `frontmatter does not parse`, canonical `frontmatter license value is not <license>`, duplicate frontmatter `license:`, continued frontmatter `license:`, and split-line or single-line hex-escaped frontmatter license tokens ALWAYS carry `allowlistable: false` and can never be exempted by `scan_allowlist`. Only single-line unescaped false-positive hits (`Business Source License marker`, `SPDX-License-Identifier value is not <license>`, and single-line unsplit unescaped `LICENSE_TOKEN_DETAIL`) are eligible.
  - **F2 (exact multi-hit pin):** Every hit in a file is checked individually by exact `line_sha256`; an allowlisted first hit never shadows a second un-allowlisted hit, and `check-updates` never auto-synthesizes allowlist entries.
  - **F3 (audit provenance):** `validateLockfile` requires every `foreign_license_marker` entry's `reason` to cite a dated CLO ruling (`/\bCLO\b/i` and `/\b20\d{2}-\d{2}-\d{2}\b/`) and `ADR-347`.
  - **F4 (zero baseline):** All 6 current packs carry **0** `foreign_license_marker` entries at their pins.
- **Optional `REVIEW` pinning & PR-body rendering:** `REVIEW` findings remain report-only (never blocking weekly syncs) and may optionally be pinned in `scan_allowlist` by `(path, rule_id, line_sha256)`. `report.json` (`schema_version: 2`) separates `unpinned_review_findings` from `allowlisted_findings`, and `.github/workflows/scheduled-provider-skills-sync.yml` renders a sanitized `### New / Unpinned REVIEW Findings` section (capped at 25/provider, 60 total) in sync PR bodies and up to 10 matched findings in blocked-provider alert issues.
- **Re-audit runbook (updated for v2):** With rule+matched-line pinning active, unrelated upstream edits to an allowlisted file no longer invalidate its pin, retiring Amendment (2)'s interim azure churner exemption. A block now fires only on a new finding or a changed matched line, whose exact `path:line`, `rule_id`, `line_sha256`, and sanitized snippet are reported directly in `report.json` and the blocked issue.

### Scoped content-diff gating & 21-day staleness refresh (CTO T2.1–T2.2, T3.1–T3.2)

- `checkSingleProviderUpdate` and `checkProviderUpdates` are exported non-mutating seams with injectable `{ fetchImpl, scanScriptPath, nowDate }` (`isProviderKeptPath` and `verifyArchiveLicenseAndNotice` consolidated across `hydrateProvider` and `check-updates`).
- When `daysStale < STALENESS_REFRESH_DAYS` (`21`) and GitHub's Compare API returns a non-truncated `ahead`/`identical` diff (`files.length < 300` and `total_commits < 250`) with zero paths (`filename` and `previous_filename`) matching `isProviderKeptPath`, `check-updates` fast-paths to `unchanged` (`reason: "no_scoped_diff"`) with zero tarball downloads.
- Otherwise, `check-updates` downloads both candidate and previous tarballs and computes an authoritative raw `.md` SHA-256 diff (`added_count`, `modified_count`, `removed_count`) *before* hydration or scanning. Zero-scoped-diff commits classify as `unchanged` unless `computeDaysStale(last_verified, nowDate) >= STALENESS_REFRESH_DAYS` (`21`), in which case both `headSha === commit_sha` and zero-diff `headSha !== commit_sha` verify, scan, prune obsolete allowlist tuples, and refresh `last_verified` (`refresh_reason: "staleness_refresh"`) at least 9 days before `stale_warn` (day 31).

### Local CLI outbound GitHub egress disclosure (`#14067`)

- Companion disclosure landed in the same PR across `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, their three Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`), `LEGAL_DOC_SHAS`, and `knowledge-base/legal/compliance-posture.md` (CLO Rulings 0–6), documenting local CLI `sync-providers.mjs hydrate` (`github.com` / `codeload.github.com`) as the fourth direct third-party CLI request path alongside Hosted Concierge's zero runtime outbound egress.
