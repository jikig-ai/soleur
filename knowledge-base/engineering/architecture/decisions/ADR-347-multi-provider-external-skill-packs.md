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

1. **Single O(1)-budget core router + out-of-git lockfile:** Ship one thin skill (`plugins/soleur/skills/provider-skills/SKILL.md`, 18 description words) and one committed lockfile (`plugins/soleur/providers.lock.json`) pinning each provider by 40-char `commit_sha`, `archive_sha256`, `license_sha256`, nullable `notice_sha256`, SPDX license allowlist (`Apache-2.0`, `MIT`, `BSD-2-Clause`, `BSD-3-Clause`), markdown-only globs, deterministic strip rules, and content-SHA-256-pinned `scan_allowlist` entries for audited false positives. **Zero upstream skill bytes are committed to git.**
2. **Zero-dependency Node ESM hydrator & scrubber (`plugins/soleur/scripts/sync-providers.mjs`):** One script powers CLI harnesses, Concierge Docker image builds, and GitHub Actions identically:
   - Redirect-manual HTTPS downloads allowlisted strictly to `github.com` and `codeload.github.com` with mandatory `archive_sha256` verification.
   - Pure-JS ustar/PAX/GNU-LongName extraction rejecting symlinks, hardlinks, `..` traversal, absolute paths, and every file outside `.md`, `LICENSE`, and `NOTICE`.
   - Deterministic stripping of upstream feedback-filing sections with Apache-2.0 §4(b) modification headers and fail-closed post-strip verification, preserving verbatim upstream `LICENSE` and `NOTICE`.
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

- Adding any future permissive-license provider (GCP, Vercel, Supabase, Stripe) is a declarative entry in `plugins/soleur/providers.lock.json` with O(0) additional prompt budget and O(0) git bloat. (See Amendment 2026-12-13: a vendor whose feedback sections take a new shape also needs a new strip rule in `sync-providers.mjs`.)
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
