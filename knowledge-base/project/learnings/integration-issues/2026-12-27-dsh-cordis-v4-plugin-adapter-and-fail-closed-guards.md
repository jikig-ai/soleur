---
title: "DSH Cordis v4 Plugin Adapter: Empirical API Realities and Fail-Closed Guard Hardening"
date: 2026-12-27
category: integration-issues
tags:
  - dsh
  - harness-adapter
  - cordis-v4
  - security
  - fail-closed
  - symlink-containment
related_issues:
  - "#14820"
  - "#14822"
related_pr: "#14816"
related_adr: "ADR-357"
---

# DSH Cordis v4 Plugin Adapter: Empirical API Realities and Fail-Closed Guard Hardening

## Context

Adding local Developer Preview support for `@deepseek-ai/dsh@0.3.0-rc.5` (compatible with DeepSeek Harness, Cordis v4 runtime, Node.js ESM) required binding Soleur's canonical shell guards, 70 agent presets, 114 canonical skills, command overlays, and stateless rules injection without adding any `@deepseek-ai/*` runtime dependency or copying Soleur's skill/agent corpus.

## Key Technical Findings (Verified Live on `@deepseek-ai/dsh@0.3.0-rc.5`)

1. **Cordis v4 `inject` map shape and `dsh --patch` loader:**
   - Cordis v4 plugins declare dependencies as `export const inject = { tools: { required: true }, ... }` (object map), not `{ required: [...], optional: [...] }`.
   - `dsh --patch` loads raw TypeScript `.ts` directly under Node.js v26 (`erasableSyntaxOnly`) when `name:` is a literal relative string (`./cordis-host.ts`); YAML `!!js` expressions are rejected on `name:`.
   - `dsh plugin add` spawns `pnpm`; `--patch` works with zero `pnpm` dependency.
2. **Host-singleton `dsh-sandbox-policy` and honest review-seat isolation:**
   - `dsh-sandbox-policy` is a host-level singleton service. Attempting to re-mount it inside a per-preset `plugins:` array throws `service "sandboxPolicy" has been registered`.
   - Review-seat isolation on DSH is therefore enforced fail-closed in `ctx.on("tools/pre-execute")` + monotonic `ctx.tools.guard` via a closed read-only non-shell tool allowlist (`REVIEW_ALLOWED_NON_SHELL_TOOLS`, blocking `write`, `edit`, `apply_patch`, `subagent`, `subagent_fork`, `workflow`, `web_fetch`, `web_search`), canonical `review-seat-guard.sh` invocation, and linked-worktree write-grant denial/revocation — and documented honestly as tool-guard isolation (downgraded relative to per-preset OS `read-only` sandbox).
3. **Fail-closed guard ordering and short-circuit defense:**
   - `tools/pre-execute` and `tools.guard` must attach **first** inside `apply(ctx)`, before any optional service (`shellEnv`, `systemPrompt`, `commands`, `skills`, `agentPresets`), and every optional service must be isolated in its own `try/catch` so an upstream API change cannot abort guard registration.
   - `seenByPreExecute: WeakSet<object>` ensures `tools.guard` refuses any call whose `pre-execute` handler was bypassed or short-circuited on an `ask` verdict.
4. **Bidirectional linked-worktree containment (closing cross-repo hijack):**
   - Checking only that `<wtGitDir>/gitdir` points back to `<session>/.git` is insufficient: an attacker-controlled directory can forge a self-consistent `gitdir` back-pointer while setting `commondir` to a victim repository's `.git`.
   - Safe verification requires all three invariants with `O_NOFOLLOW`: (a) `commondir` content is strictly `"../.."`, (b) `dirname(realpathSync(wtGitDir)) === join(realpathSync(gitCommonDir), "worktrees")`, and (c) `<wtGitDir>/gitdir` is a regular non-symlink file resolving to `realpathSync(<session>/.git)`.
   - Store disposers returned by `registerWritableRoot` per session so switching a session to a review preset revokes any prior worktree grant.
5. **Preventing untrusted repo RCE via intermediate symlinks:**
   - Never execute `<repoDir>/.claude/hooks/session-rules-loader.sh` from an arbitrary workspace.
   - When checking whether `repoDir` is the trusted Soleur checkout matching `pluginRoot`, `lstatSync(join(repoDir, "plugins", "soleur"))` only checks the leaf (`soleur`), NOT the intermediate `plugins` segment! An untrusted repo with `plugins -> <soleur>/plugins` bypasses leaf-only `lstatSync`.
   - Compare `realpathSync(repoDir)` directly against `dirname(dirname(realpathSync(pluginRoot)))` (verifying `basename(pluginsDir) === "plugins"` and `basename(realPluginRoot) === "soleur"`).
6. **Skills provider containment & zero-duplication mounting:**
   - Mounting skills via `ctx.skills.registerProvider` avoids YAML `baseUrl` profile-directory resolution drift and mounts all 114 canonical skills directly.
   - `readCanonicalSkillBody(pluginRoot, skillPath)` must strictly verify `skillPath` is `<realPluginRoot>/skills/<name>/SKILL.md` (single directory segment, regular non-symlink file via `O_NOFOLLOW`) so no caller can read arbitrary host files.
7. **Package exports containment & doc freshness parity:**
   - `packages/dsh-plugin/package.json` `"exports"` and `dsh.bundle.patch` must stay `./`-rooted (`./index.ts`, `./cordis.patch.yml`) rather than using illegal `"../../"` paths that fail Node ESM package export validation.
   - When updating Eleventy pages with `last_updated`, keep frontmatter `date` in sync so `WebPage.dateModified` matches the rendered byline (`seo-aeo-drift-guard.test.ts`).

## Session Errors

1. **Slice 0 Cordis v4 boot & API mismatches (`invalid plugin`, `ctx.tools.addGuard`, `ctx.sessions.create`, `inject` shape)** — Recovery: Inspected installed `@deepseek-ai/dsh@0.3.0-rc.5` dist modules and booted via real `dsh headless --patch`, recording all 10 live anchors in `measurements.md` before writing production code. — **Prevention:** Always run a Slice 0 empirical runtime probe against the pinned upstream package before drafting adapter hooks or wire schemas (AP-021).
2. **Live canary catch #1 (`cordis.patch.yml` `!!js` rejected on `name:`)** — Recovery: Replaced `!!js` expression with literal relative path `./cordis-host.ts`. — **Prevention:** Keep `dsh-live-canary.sh` exercising the real `dsh headless --patch` boot path on every adapter change.
3. **Live canary catch #2 (`TypeError: command "help" input hint must not be empty`)** — Recovery: Omitted `input` property in `ctx.commands.register` when `inputHint` is empty and `.trim()`-ed `rawInput`. — **Prevention:** Verify all registered commands via live canary boot and unit tests covering empty input hints.
4. **Live canary catch #3 (`service "sandboxPolicy" has been registered` inside review preset)** — Recovery: Removed nested `dsh-sandbox-policy` from presets, enforced review-seat isolation fail-closed via closed `REVIEW_ALLOWED_NON_SHELL_TOOLS` allowlist + `review-seat-guard.sh` + worktree grant denial, and updated docs/ADR/dispositions honestly to `downgraded`. — **Prevention:** Never claim OS-level sandbox isolation without live-testing per-preset service mounting in the target runtime.
5. **Live canary catch #4 (`baseUrl` profile-dir drift and sequential preset boot race)** — Recovery: Switched to `ctx.skills.registerProvider` and `Promise.all` preset registration; added live canary count assertions (`70` presets, `121` skills). — **Prevention:** Assert exact discovered skill and preset counts in the live canary so silent empty-mount regressions fail immediately.
6. **Review-caught security & parity gaps (fake worktree hijack, intermediate `plugins` symlink bypass in `isTrustedSoleurCheckout`, missing `SessionStart` disposition row for `compaction-state.sh`, `"../../"` package exports, `getting-started.njk` `date`/`last_updated` mismatch)** — Recovery: Closed all findings inline with dedicated negative regression tests in `dsh-plugin.test.ts` and `dsh-dispositions.test.ts`, updated `date: 2026-12-27`, and re-verified with User-Impact and Security Sentinel reviewers (`CONCUR`). — **Prevention:** Whenever authenticating a directory path against a trusted root, compare `realpathSync(candidate)` directly against the derived trusted ancestor rather than `lstatSync` on a multi-segment child path; pair every `hooks.json` registration 1:1 by `(event, script)` in disposition tests; keep Eleventy `date` and `last_updated` aligned on doc edits.
7. **Incorrect script paths when invoking repo linters (`review-scan-gate.sh`, `c4-count-parity.test.sh`)** — Recovery: Located `plugins/soleur/skills/review/scripts/review-scan-gate.sh` and ran it cleanly (`unscannable=0`, 0 findings on new files). — **Prevention:** Resolve skill script paths from `plugins/soleur/skills/<skill>/scripts/` rather than assuming top-level `scripts/`.
