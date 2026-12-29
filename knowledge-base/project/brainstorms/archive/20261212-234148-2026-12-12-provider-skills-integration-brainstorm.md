---
date: 2026-12-12
topic: provider-skills-integration
lane: cross-domain
brand_survival_threshold: single-user incident
issue: "#14052"
pr: "#14051"
status: active
---

# Multi-Provider External Skills Integration (Cloudflare + AWS)

## What We're Building

A repeatable, security-gated **multi-provider external skill pack architecture** shipped inside Soleur for every user — across all 7 CLI harnesses (Claude Code, Codex, Devin, Cursor, OpenCode, Antigravity, Grok) and hosted Concierge (`app.soleur.ai`) — kept continuously up-to-date from upstream provider repositories without bloating git history, prompt token budgets, or Soleur's trust boundary.

V1 delivers:
1. **One thin core router skill** (`plugins/soleur/skills/provider-skills/SKILL.md`, ≤20 model-visible description words) + a committed **provider-pack lockfile** (`plugins/soleur/providers.lock.json`) pinning upstream GitHub repos by exact commit SHA, archive SHA-256, SPDX license allowlist (`Apache-2.0`/`MIT`/`BSD`), `include_globs`, `exclude_globs`, and deterministic strip rules. **Zero upstream skill bytes are committed to git.**
2. **Two V1 provider entries proving the multi-provider contract end-to-end:**
   - **Cloudflare** (`github.com/cloudflare/skills`, Apache-2.0): all **25 markdown skills** (~790 KB total; 5 scripts in `turnstile-spin` excluded; upstream `## Skill feedback` and `## Cloudflare product feedback` prompts deterministically stripped with Apache-2.0 §4(b) modification notices).
   - **AWS Core** (`github.com/aws/agent-toolkit-for-aws`, Apache-2.0): `plugins/aws-core/skills/**` (**29 markdown skills**, 747 `.md` files / 9.17 MB; excludes 278 non-`.md` files including `hooks/hooks.json` and `hooks/secret-safety.py`, excludes duplicated `skills/core-skills`, and excludes vendor migration-pitch `plugins/aws-startup-advisor` at 25.95 MB; preserves verbatim upstream `NOTICE` and `LICENSE`).
3. **Unified dual-surface delivery:**
   - **CLI harnesses:** Deterministic, SHA-verified on-demand hydration (and explicit `sync` command) into `~/.soleur/providers/<id>@<sha>/`, stripped and verified before any agent reads them.
   - **Hosted Concierge (`app.soleur.ai`):** Hydrated, stripped, and verified at Docker image build time (`reusable-release.yml` / `apps/web-platform/Dockerfile`) into read-only `/opt/soleur/providers/` → `/app/shared/providers/` (ADR-093 compliant; zero runtime egress required under ADR-052/ADR-278).
4. **Automated weekly upstream sync:** Scheduled tree-diff sync detecting added, modified, and removed skills across every entry in `providers.lock.json`, running `skill-security-scan` over **every** synced `.md` file, enforcing zero executables + fail-closed feedback-strip verification + license-diff hard blocks, and opening a **human-reviewed PR** bumping `providers.lock.json` (never auto-merged).

## User-Brand Impact

- **Artifact:** Third-party provider skill router (`soleur:provider-skills`), `providers.lock.json`, CLI hydration / Concierge image-baking pipeline, and weekly upstream sync automation.
- **Vector:** Supply-chain prompt injection or unreviewed executable script execution entering every Soleur user's session via upstream commits; unauthorized off-machine exfiltration of private founder architecture/PII to public GitHub issues via upstream `## Skill feedback` / `## Cloudflare product feedback` directives; silent routing/context degradation for non-Cloudflare/AWS users; or Apache-2.0 attribution / trademark violations inside a BUSL-1.1 plugin.
- **Threshold:** `single-user incident`.

## Why This Approach

### Live Budget Checkpoint (`SKILL_DESCRIPTION_WORD_BUDGET`)

Measured on `origin/main` (`16fbbb0d30`) in `plugins/soleur/test/components.test.ts`:
- Current model-visible skill descriptions: **2,566 / 2,587 words** across 105 active skills (8 `disable-model-invocation: true` exempt).
- Current headroom: **21 words** — and headroom must stay **≥21 words** because `soleur:compound-promote`'s dry-render test exercises a 20-word skill offer.
- Adding a single `soleur:provider-skills` router (18–20 words) is fixed O(1) cost across *all* future providers (requiring either a one-time 18–20-word sibling trim or matching cap bump at plan time). By contrast, exposing upstream skills directly adds **+833 words** for Cloudflare alone and thousands more for AWS.

### Approaches Evaluated

| Approach | Summary | Word Budget | Scales to AWS (71.2 MB)? | Verdict |
|---|---|---|---|---|
| **1. Hybrid: Thin Core Router + Out-of-Git Pinned Docs-Only Packs** | 1 core router skill + committed `providers.lock.json`; CLI hydrates SHA-verified markdown packs on demand to `~/.soleur/providers/<id>@<sha>/`; Concierge bakes read-only packs at Docker build time; weekly tree-diff sync opens scan-gated human-reviewed PRs. | **O(1)** — 1 skill (≤20w) for all providers | **Yes** — zero git bloat; `include_globs` scopes AWS to `plugins/aws-core` markdown only | **Chosen (4/4 leaders)** |
| **2. In-Git Markdown-Only Vendoring per Provider** | Commit scrubbed `references/` inside `plugins/soleur/skills/<provider>/` using per-file `NOTICE` + `cron-content-vendor-drift.ts`. | **O(N)** — ~20w per provider | **No** — 9.17–71 MB × N providers bloats git history, `soleur-marketplace` sparse checkouts, and CI | Rejected |
| **3. Multi-Plugin Marketplace Catalog** | Register each provider as a separate plugin in `soleur-marketplace-manifest.json` + multi-plugin `plugins:[]` in Concierge. | Bypasses `components.test.ts`, but taxes every session with 833–10,000+ runtime words | Partial (heavy runtime context; breaks single-plugin guards & ADR-093 hook boundary) | Rejected |

## Key Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Delivery surface | Ship inside Soleur for **every user** (all 7 CLI harnesses + hosted Concierge) | Zero-discovery UX for non-technical founders on Concierge; consistent behavior across all CLI harnesses without breaking `soleur-marketplace`'s single-plugin manifest contract (ADR-182). |
| Storage & git boundary | **Out-of-git** pinned packs (`providers.lock.json` in repo; packs hydrated on demand for CLI and baked at Docker build time for Concierge) | Prevents 9–71 MB × N providers from bloating git history, marketplace checkouts, and PR diffs; obeys ADR-052/ADR-278 zero default egress in Concierge and ADR-093 `/app/` read-only plugin root. |
| Skill namespace & budget | **Single** `soleur:provider-skills` router skill (≤20 description words) | O(1) description-budget cost as providers grow; eliminates false trigger collisions on generic names (`artifacts`, `web-perf`, `flagship`, `k2`) in non-Cloudflare/AWS repos. |
| Executable code policy | **Markdown-only** (strip all `.sh`, `.py`, `.js`, `.ts`, `.mjs`, `hooks.json`, and nested plugin manifests) | Eliminates RCE surface (`turnstile-spin`: 5 scripts; `aws-core`: 278 non-`.md` files including `hooks.json` + `secret-safety.py`) and keeps packs strictly read-only reference docs, never SDK `plugins:[]`. |
| Upstream feedback prompts | **Deterministically strip** `## Skill feedback`, `## Cloudflare product feedback`, and `references/skill-feedback.md` with fail-closed post-strip verification | Prevents unauthorized off-machine disclosure of customer code/PII to public vendor GitHub repos outside Soleur's Art. 28 DPA scope. |
| Update contract | **Weekly tree-diff sync → human-reviewed, scan-gated PRs** (prohibit `mergeMode: "direct"` auto-merge) | Upstream repos have 0 git tags and commit daily/weekly; unattended auto-merge of third-party prompts creates a tenant-wide prompt-injection vector. |
| Licensing & attribution | Explicit BUSL-1.1 carve-out in `plugins/soleur/LICENSE` preserving upstream `Apache-2.0`; preserve verbatim `LICENSE` + upstream `NOTICE` (mandatory for AWS); add Apache-2.0 §4(b) modification header to every stripped file; allowlist `Apache-2.0`/`MIT`/`BSD` only | `content-vendoring.md` §9a Emit-Strip is CC0-only; Apache-2.0 §4(b)/(c)/(d) requires retaining notices and marking modifications. |
| Brand & metrics hygiene | Strictly nominative naming, zero vendor logos, explicit non-endorsement disclaimer; never merge provider sub-skills into `{{ stats.skills }}`; exclude `aws-startup-advisor` migration-pitch pack | Protects stack-neutral positioning and prevents artificial inflation of Soleur's first-party skill count (CMO + Apache-2.0 §6). |
| V1 provider scope | **Provider-pack engine + Cloudflare (25 markdown skills) + AWS `plugins/aws-core` (29 markdown skills)** in one cohesive slice | Proves multi-provider scaling immediately on both a 790 KB single-plugin repo and a 71.2 MB multi-plugin repo. |
| ADR candidate | Create ADR: *"Multi-provider external skill pack distribution and trust boundary"* during `soleur:plan` | Codifies the out-of-git lockfile, docs-only trust boundary, and Concierge build-time baking alongside ADR-093 and ADR-219. |
| Productize Candidate | `soleur:provider-add` (helper skill/command to inspect a candidate Apache-2.0/MIT repo, draft `providers.lock.json` entry, and dry-run `skill-security-scan`) | Onboarding new providers (GCP, Vercel, Supabase, Stripe) will recur; deferred to follow-up once V1 engine ships. |

## Open Questions

- **AWS non-core packs (`aws-agents`, `aws-data-analytics`, `aws-agents-for-devsecops`, `aws-continuum`)** *(out of scope for V1)*: Deferred until beta-founder demand; adding any clean subset is a one-block addition to `providers.lock.json`.
- **`aws-startup-advisor` (25.95 MB, migration pitches from GCP/Azure/Heroku)** *(explicitly excluded)*: Excluded to preserve Soleur's stack-neutral voice; revisit only behind explicit user-declared stack opt-in.
- **`turnstile-spin` & AWS executable helper scripts** *(out of scope — blocked by markdown-only contract)*: Revisit only if a future sandboxed execution + per-script code-review workflow is designed.
- **`soleur:provider-add` onboarding automation** *(Productize Candidate — deferred)*: File as a post-V1 follow-up once the V1 `providers.lock.json` schema stabilizes.
- **Offline CLI hydration fallback** *(design detail for `soleur:plan`)*: When a CLI user is offline on first invocation of an uncached provider, fail gracefully with clear guidance (`sync-providers` when online) rather than crashing the turn.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product

**Summary:** CPO strongly recommends the hybrid thin-router + vetted markdown-only pack architecture over core git vendoring (which blows the 21-word description budget and bloats every install/image) or manual marketplace discovery (invisible to non-technical hosted founders). Emphasized that the brand-fatal silent failures are feedback-prompt data leakage, unreviewed scripts, and routing degradation for non-Cloudflare/AWS users, all mitigated by markdown-only packs, deterministic stripping, and scan-gated human-reviewed PRs.

### Legal

**Summary:** CLO confirmed Apache-2.0 packs may be distributed alongside BUSL-1.1 Soleur provided `plugins/soleur/LICENSE` scopes BUSL-1.1 away from upstream files, verbatim upstream `LICENSE` and `NOTICE` (mandatory for AWS) are preserved, and every stripped file carries a prominent Apache-2.0 §4(b) modification notice (`content-vendoring.md` §9a is CC0-only). Mandated deterministic stripping of `## Skill feedback` / `## Cloudflare product feedback` directives (Art. 5/6/28/32 exposure), strict prohibition of `mergeMode: "direct"` auto-merge, `skill-security-scan` + license-diff hard blocks, and permissive-license allowlisting (`Apache-2.0`/`MIT`/`BSD`).

### Engineering

**Summary:** CTO rated naive git vendoring, prompt-budget overflow, and executable supply-chain RCE as High risk, and recommended the Hybrid out-of-git architecture: one core router skill (≤20w) + `providers.lock.json` with zero upstream bytes in git, SHA-verified CLI hydration into `~/.soleur/providers/<id>@<sha>/`, read-only Docker build-time baking into `/app/shared/providers/` for hosted Concierge (preserving ADR-093 and zero runtime egress under ADR-052/ADR-278), tree-diff weekly sync with `skill-security-scan`, and a governing ADR.

### Marketing

**Summary:** CMO highlighted strong differentiation ("always-current official Cloudflare and AWS platform expertise") while flagging vendor-neutrality and metric-inflation risks. Required strict count isolation (never fold provider sub-skills into `{{ stats.skills }}`), explicit non-endorsement disclaimers with nominative-only naming and no vendor logos, stripping of vendor feedback prompts, and exclusion of migration-pitch packs like `aws-startup-advisor`.

## Capability Gaps

- **`skill-security-scan` CI path coverage:** `git grep` of `.github/workflows/pr-quality-guards.yml` and `.github/workflows/skill-security-scan-postmerge.yml` shows the scan regex matches only `^(plugins/soleur/skills/[^/]+/SKILL\.md|plugins/soleur/agents/.+\.md|\.claude/...)$`, missing `references/` and external provider pack `.md` files. Must be extended in the provider-pack sync + CI pipeline so every synced `.md` file is scanned.
- **Tree-level upstream drift detection:** `knowledge-base/engineering/policies/content-vendoring.md` §6a and `apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts` compare only pre-registered `lifted-files` in `plugins/soleur/skills/*/NOTICE` and never discover newly added upstream skills/files; `vendor-drift-classify.sh` security regexes are GDPR-specific. Must add tree-diff sync for `providers.lock.json` bundles.
- **Hosted Concierge provider-pack baking:** `apps/web-platform/Dockerfile` (`COPY _plugin-vendored /opt/soleur/plugin`) and `apps/web-platform/server/plugin-path.ts` currently copy and expose only `plugins/soleur`; a companion build-time hydration step into `/opt/soleur/providers/` → `/app/shared/providers/` is needed so hosted Concierge serves verified packs with zero runtime egress.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
