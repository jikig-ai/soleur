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

- Adding any future permissive-license provider (GCP, Vercel, Supabase, Stripe) is a declarative entry in `plugins/soleur/providers.lock.json` with O(0) additional prompt budget and O(0) git bloat.
- Any 1-byte upstream change to an audited `scan_allowlist` file automatically invalidates its `content_sha256` and blocks sync until human re-audit.
- Upstream executable helper scripts remain excluded until a dedicated sandboxed execution and per-script code-review contract is designed.
