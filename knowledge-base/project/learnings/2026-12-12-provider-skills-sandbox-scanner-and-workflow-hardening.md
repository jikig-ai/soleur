---
title: "Provider skills integration: check-supply-chain bash local bug, Layer-1 support-persona parity, and Tier-B workflow gates"
date: 2026-12-12
category: engineering
module: plugins/soleur/scripts/sync-providers.mjs
tags:
  - provider-skills
  - skill-security-scan
  - sandbox
  - github-actions
  - infra-privileged
  - apache-2.0
issue: 14052
pr: 14051
---

# Learning: Provider skills integration — scanner `check-failed` bug, Layer-1 persona parity, and Tier-B workflow gates

## Problem

While building and reviewing multi-provider external skill pack hydration (`#14052` / PR `#14051`, ADR-346), multi-agent review and live 954-file scanning uncovered four high-leverage defect classes that would otherwise have failed silently or reddened required CI gates:

1. **Bash `local` expansion order bug hidden by stub-shaped `check-failed` matching:** `plugins/soleur/skills/skill-security-scan/scripts/check-supply-chain.sh` declared `local pkg="$1" eco="$2" key="$eco:$pkg"` on one line. In Bash, all arguments to `local` are expanded before any binding takes effect, so under `set -u` every file mentioning `npm install` / `pip install` / `cargo add` / `go get` crashed with `eco: unbound variable`. `run-scan.sh` converted the crash into exit `0` + `verdict: REVIEW` + `- **check-failed** (REVIEW) line 0: \`category script error\``, and `sync-providers.mjs` initially matched only synthetic stub text (`rule_id: check-failed`), failing open on real crashes.
2. **Layer 1 `PreToolUse` `allow` short-circuiting Layer 2 `canUseTool` persona rules:** Adding `isReadOnlyProviderPath()` to `sandbox-hook.ts` without threading persona/read-only state caused Layer 1 (`PreToolUse` returning `permissionDecision: "allow"`) to approve `/usr/local/share/soleur/providers/**` reads for `support` sessions before Layer 2 (`permission-callback.ts` `ctx.persona === "support"`) was consulted.
3. **Shared-module mock blast radius in Vitest:** Adding `isReadOnlyProviderPath` directly to `apps/web-platform/server/sandbox.ts` broke `permission-callback-sdk-tools.test.ts` (and risked 42 sibling tests) because those suites stub `vi.mock("../server/sandbox", () => ({ isPathInWorkspace }))`.
4. **Repository CI workflow invariants:** Adding a standalone PR job to `pr-quality-guards.yml` broke `pr-fanout-ledger.test.sh` (6 > 5) and `changed-path-readers.test.sh` (`|| true`); calling `mint-infra-app-token` in a single unprivileged job broke `test-infra-privileged-tier-census.sh` (`G1b`, `G7f`); passing `Authorization: Bearer ${GH_TOKEN}` to `curl` triggered `lint-shell-trace-credential-refusal.py`; and inline `gh pr create` tripped `CI/lint-bot-statuses` (`lint-bot-synthetic-completeness.sh`).

## Root Cause & Solutions

1. **Split Bash `local` declarations and test real scanner output shapes:** Split `local pkg="$1" eco="$2"` and `local key="$eco:$pkg"` onto separate lines in `check-supply-chain.sh`, matched `- **check-failed**` in `sync-providers.mjs:scanHydratedPack`, and made `provider-skills.test.ts` Mutation 4 emit real `run-scan.sh` markdown lines. Result: 7 silent crashes in `cloudflare/skills` and 25 in `aws-core` disappeared immediately (`cloudflare` REVIEW count dropped `6 -> 0`, `aws-core` `64 -> 39`, `check-failed=0` across all 954 files).
2. **Enforce persona boundaries symmetrically at Layer 1 and Layer 2:** Added `SandboxHookOptions { allowProviderReads?: boolean }` to `createSandboxHook`, passed `{ allowProviderReads: !sandboxReadOnly }` in `agent-runner-query-options.ts`, and asserted Layer-1 + Layer-2 `support` denial in `apps/web-platform/test/provider-skills-sandbox.test.ts`.
3. **Isolate new helpers from heavily mocked modules:** Moved `READ_ONLY_PROVIDER_TOOLS` and `isReadOnlyProviderPath` into `apps/web-platform/server/provider-path.ts` (keeping `sandbox.ts` exports unchanged so all 42 `vi.mock("../server/sandbox")` suites stayed green).
4. **Follow Soleur's workflow containment & Tier-B templates:** Folded `provider-skills-lockfile-guard` into `pr-quality-guards.yml`'s `detect` + `quality-advisory` umbrella (keeping 5 jobs); split `scheduled-provider-skills-sync.yml` into `check` (unprivileged) -> `open-pr` (`environment: infra-privileged`, `GIT_CONFIG_COUNT`, `gh api -X DELETE /installation/token`, PR commits API for human-commit detection) -> `notify`; updated `test-infra-privileged-tier-census.sh` (`G7f`: `4 -> 5`) + `infra-credential-tiers-8209.md`; and added a content-pinned SHA-256 exemption in `scripts/lint-bot-synthetic-completeness.sh`.

## Session Errors

1. **Inline Python stdin/heredoc syntax errors during early `cloudflare/skills` recon:**
   - **Prevention:** Write ad-hoc inspection payloads to `mktemp` and pass the path as a positional argument (`python3 - "$TMPJSON"`) instead of mixing inline JSON and stdin.
2. **`ADR-345` ordinal collision discovered on rebase onto `origin/main`:**
   - **Prevention:** Treat branch-chosen ADR ordinals as provisional and re-verify against freshly fetched `origin/main` before commit and again before merge.
3. **Unit test scanner stub read stdin instead of `$1`, and Mutation 4 stubbed synthetic `rule_id: check-failed` instead of real `run-scan.sh` output:**
   - **Prevention:** Mirror the real CLI invocation signature (`$1`) and copy exact stdout lines from a real tool run when writing test stubs.
4. **Live `cloudflare/skills` `turnstile-spin/README.md` referenced `references/skill-feedback.md` outside a `## Skill feedback` heading, and `scrubProviderFile` mutated clean whitespace-only files:**
   - **Prevention:** Run live hydration against real upstream repositories during development, strip feedback references with a fence-aware scanner, and gate modification headers strictly on actual directive removal.
5. **Adding `isReadOnlyProviderPath` to `apps/web-platform/server/sandbox.ts` broke `permission-callback-sdk-tools.test.ts` (`vi.mock("../server/sandbox")`):**
   - **Prevention:** Before adding a new export to a core server module, grep `vi.mock.*<module>` across `apps/web-platform/test/` and place new independent helpers in a sibling module when dozens of partial mocks exist.
6. **Layer 1 `createSandboxHook` initially omitted `allowProviderReads: !sandboxReadOnly` for `support` persona:**
   - **Prevention:** Whenever adding a Layer 2 `permission-callback.ts` persona rule, verify Layer 1 `sandbox-hook.ts` and `agent-runner-query-options.ts` in the same edit and assert both layers in tests.
7. **Root `README.md` and `model.c4` skill counts lagged at `113` after adding `provider-skills` (114th skill), and `ADR-346` included forbidden `adr:` frontmatter + `MD032` list spacing:**
   - **Prevention:** Run `bash scripts/sync-readme-counts.sh --check`, `bash scripts/check-adr-ordinals.sh`, `bash scripts/markdown-lint.sh`, and check `model.c4` counts whenever adding a skill or ADR.
8. **New workflow additions tripped `pr-fanout-ledger.test.sh`, `changed-path-readers.test.sh`, `test-infra-privileged-tier-census.sh`, `lint-shell-trace-credential-refusal.py` (`curl -H Authorization`), and `lint-bot-synthetic-completeness.sh` (`CI/lint-bot-statuses`):**
   - **Prevention:** Whenever adding or editing `.github/workflows/*.yml`, run the full workflow guard bundle (`pr-fanout-ledger.test.sh`, `changed-path-readers.test.sh sentinel`, `test-infra-privileged-tier-census.sh`, `lint-shell-trace-credential-refusal.py`, `lint-bot-synthetic-completeness.sh`, `lint-umbrella-aggregate.sh`) locally before pushing.
9. **`@soleur/opencode` npm packaging (`install-opencode-adapter.ts` / `sync-npm-package.ts` / `packages/opencode-plugin/package.json`) initially omitted root-level `providers.lock.json`:**
   - **Prevention:** When adding a new root-level runtime asset inside `plugins/soleur/`, check `PAYLOAD_DIRS`/`PAYLOAD_FILES` in `install-opencode-adapter.ts` and `packages/opencode-plugin/package.json`.
10. **Running `check-supply-chain.sh "$file"` without stdin hung because category scripts read stdin:**
    - **Prevention:** Invoke `run-scan.sh "$file"` (or redirect `< "$file"` when debugging individual `check-*.sh` scripts).
