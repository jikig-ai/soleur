---
title: "Vercel provider-skills evaluation: repo disambiguation, 12-line Apache-2.0 license discharge, and sync-providers.mjs dry-run"
date: 2026-12-14
category: engineering
module: plugins/soleur/skills/provider-skills
tags:
  - provider-skills
  - adr-347
  - vercel
  - licensing
  - skill-security-scan
issue: 14167
pr: 14166
---

# Learning: Vercel provider-skills evaluation and `sync-providers.mjs` dry-run

## Problem

When evaluating Vercel's skill repositories for ADR-347 (`soleur:provider-skills`), three distinct upstream repositories are easy to conflate, and ad-hoc shell wrappers around `run-scan.sh` can misread verdicts or hang when passed a directory instead of calling `sync-providers.mjs`'s exported pipeline directly.

## Root Cause & Solutions

1. **Three Vercel repos have different roles and ADR-347 eligibility:**
   - `vercel-labs/skills` (MIT): the `npx skills` CLI package manager (`skills.sh`). Its `skills/` directory contains only `find-skills`, whose purpose is running `npx skills add` — incompatible with ADR-347's pinned, zero-unvetted-install boundary.
   - `vercel-labs/agent-skills`: 9 skills, but zero `LICENSE` file anywhere in the tree (`"private": true` in `package.json`) — blocked by ADR-347 Criterion 1 (`ALLOWED_LICENSES` + `license_sha256`).
   - `vercel/vercel-plugin`: 41 platform skills + `vercel.md` ecosystem graph under a 12-line Apache-2.0 Appendix header (`Copyright 2026 Vercel, Inc.`). GitHub's Licensee API reports `NOASSERTION` because the full license text is not pasted in `LICENSE`, but CLO ruled it admissible under `Apache-2.0` when `plugins/soleur/NOTICE` reproduces the 12-line grant verbatim with `Full licence text: licenses/Apache-2.0.txt`. Ten skills ship redundant `**/upstream/**` mirror copies (118 `.md` files), which should be excluded via `exclude_globs`.
2. **Use `sync-providers.mjs` exports directly for candidate dry-runs:**
   - Importing `parseTarGz`, `hydrateProvider`, and `scanHydratedPack(packDir, { jobs, allowlist })` from `plugins/soleur/scripts/sync-providers.mjs` exercises the exact production tar validator, `foreign_license_marker`, feedback-directive check, and `# skill-security-scan verdict:` parser without custom shell regex drift.

## Session Errors

1. **Guessed `plugins/soleur/skills/provider-skills/providers.lock.json` before locating `plugins/soleur/providers.lock.json`:**
   - **Triage:** one-off (discoverable via `git show` exit 1).
   - **Prevention:** Locate repo assets with `git ls-tree -r --name-only origin/main | grep <name>` before reading at a guessed subdirectory path.
2. **Passed a directory path to `run-scan.sh` (hung until cancelled) and then grepped `Verdict:` instead of `# skill-security-scan verdict:` on its output (produced a false `0` count caught by the `vercel.md` control check):**
   - **Triage:** one-off (already documented in `2026-12-12-provider-skills-sandbox-scanner-and-workflow-hardening.md` item 10 and `cq-assert-anchor-not-bare-token`).
   - **Prevention:** Invoke `sync-providers.mjs`'s `scanHydratedPack(packDir, { jobs, allowlist })` directly for multi-file pack probes instead of writing ad-hoc `run-scan.sh` shell wrappers.
3. **Assumed `parseTarGz()` returned an Array and guessed `hydrateProvider()` / `scanHydratedPack()` return and parameter shapes before reading their definitions (`parseTarGz` returns a `Map`; `hydrateProvider` returns `{ packDir, fileCount, ... }`; `scanHydratedPack` takes `(packDir, opts)`):**
   - **Triage:** one-off (discoverable via immediate `TypeError`).
   - **Prevention:** Read exported function signatures in `plugins/soleur/scripts/sync-providers.mjs` before calling them from a one-off probe script.
