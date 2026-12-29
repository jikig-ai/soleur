---
title: Codex onboarding for Soleur
last_updated: 2026-12-14
tags: [codex, harness, onboarding]
domain: engineering
---

# Soleur on Codex

Use the `soleur-codex` marketplace for the latest tested build. It delivers
skills and hooks separately so that updating a skill keeps your existing
hook approvals. Changes to the hook package still require your review.

## Install

Use a current Codex CLI, Git, Bash, jq and Node.js 22 or later. If you have
`soleur@soleur`, read [the migration steps](#migrate-an-existing-installation) first.

```bash
codex plugin marketplace add jikig-ai/soleur --ref codex-marketplace --sparse .agents/plugins --sparse plugins &&
  codex plugin add soleur-hooks@soleur-codex &&
  codex plugin add soleur@soleur-codex
```

In a new Codex session, open `/hooks` and inspect the hooks belonging to
`soleur-hooks@soleur-codex`. Approve them only if you trust the commands.
Connect bundled MCP servers when prompted. Use `$soleur:go <intent>`,
`$soleur:sync`, or `$soleur:help` in the composer.

## Migrate an existing installation

1. Keep `soleur@soleur` installed. Run the three [install commands](#install)
   above in the same Codex home. The new marketplace has its own name.
2. In a new session, use `/hooks` to review the new package. Codex stores
   approvals per plugin. This first review is necessary even if you approved
   the original plugin. Avoid starting work while both copies are active.
3. Close that session. Run the commands below together. The first check
   tolerates the old plugin while requiring the latest published files,
   all new skills and enabled, trusted hooks. If it fails, the old installation
   stays in place.

```bash
health="${CODEX_HOME:-$HOME/.codex}/plugins/cache/soleur-codex/soleur/local/scripts/codex-health.mjs"
node "$health" --check-migration &&
  codex plugin remove soleur@soleur &&
  node "$health" --latest
```

### Roll back

Keep the original marketplace. If you removed the original plugin, restore
it first with `codex plugin add soleur@soleur`. Leave the new pair installed.
In a new session, check `/hooks` for `soleur@soleur`. Review the commands again
if the original package has changed, then close that session.

Run the following together. The check verifies the original skills and hook
approvals independently. If it fails, both new packages stay installed.

```bash
health="${CODEX_HOME:-$HOME/.codex}/plugins/cache/soleur-codex/soleur/local/scripts/codex-health.mjs"
node "$health" --check-rollback &&
  codex plugin remove soleur@soleur-codex &&
  codex plugin remove soleur-hooks@soleur-codex
```

Start a fresh session after switching. Avoid running work with both copies active.

## Update and validate

The Git branch follows tested updates. Keep the branch name in `--ref`.
A full commit hash pins the installation. To request an immediate update
and check that the installed files match the published revision, run both
commands in the same Codex home.

```bash
codex plugin marketplace upgrade soleur-codex &&
  node "${CODEX_HOME:-$HOME/.codex}/plugins/cache/soleur-codex/soleur/local/scripts/codex-health.mjs" --latest
```

A successful check reports skill and hook counts, `"trusted":true`, and the
published Git revision. Without flags the check only verifies local
discovery, hook trust and the pairing of the installed packages. The check
starts a Codex app server and makes no model request. It never writes
approvals. Both `--latest` and `--check-migration` ask GitHub for the public
branch head and verify the installed packages against its committed manifest.
These checks use direct HTTPS and ignore local Git URL rewrites. If the
network or a proxy blocks verification, the check stops before migration.

- If Codex says **plugin contents changed** or reports modified hooks, review
  the new contents in `/hooks` and start a fresh session. An older session can
  retain its previous approval state. If the check already reports all hooks
  trusted, try the new session first.
- If the packages disagree or an update was interrupted, repeat the upgrade.
  If a package is missing, repeat its `codex plugin add` command.
- If the channel is behind `main`, check the [marketplace workflow](https://github.com/jikig-ai/soleur/actions/workflows/codex-marketplace.yml).
  Failed candidates leave the previous published build in place.
- The original single-plugin Git install still uses `codex plugin marketplace upgrade soleur`.
  Codex checks that whole package for changes, including skill and documentation edits.

## Work in this repository

To use the published channel from a checkout or feature worktree, add the
repository guards separately.

```bash
bash scripts/setup-codex.sh --project-only
codex
```

Trust the project when Codex prompts, then inspect both project and plugin
sources in `/hooks`. The committed `.codex/config.toml` loads the existing
session rule corpus and Bash guardrails. Plugin hooks separately load Codex
compatibility context, the browser credential guard, and existing Stop hooks.
Untrusted hooks are listed but do not execute.

Codex reads linked-worktree hooks from the shared repository root.
The setup script installs the checked-in configuration there when missing,
preserves an identical existing configuration, and refuses to overwrite
different configuration or follow a configuration symlink.

The repository's remaining Claude hooks are not automatically imported.
In particular, Claude Write/Edit hooks expect per-file payloads whereas Codex
uses `apply_patch`. These file-edit guards have different coverage.
Project permissions remain governed by Codex's own sandbox and approval policy.

To test unpublished plugin edits, use a separate Codex home. With no
`soleur-codex` packages cached, `bash scripts/setup-codex.sh` installs the
checkout as a local marketplace. Repeat `codex plugin add soleur@soleur`
after edits. Manifests intentionally omit `version` and local installs report
`local`. Restart the session and review changes in `/hooks`.

```bash
node scripts/codex-plugin-smoke.mjs
bun test plugins/soleur/test/codex-*.test.ts
bun scripts/test-codex-marketplace.ts
```

The smoke test checks the actual project and plugin trust state. It requires
access to Codex's state directory. The native integration test creates its own
temporary Git remote and Codex homes. It exercises install, migration, rollback,
and two upgrades without making a model request.

## Compatibility contract

- The Codex manifest explicitly lists both skill roots. In the tested CLI, a
  custom `skills` path replaces default discovery; naming only command wrappers
  hides the canonical skills. Native discovery tests cover both roots.
- The three command wrappers link back to `commands/`. Workflow definitions
  come from the canonical plugin.
- Agents run through Codex delegation with canonical definition paths in
  their prompts. Custom Codex agent types and Anthropic model aliases are
  unnecessary.
- Skill chaining loads each complete skill. Claude Workflow scripts require
  equivalent orchestration using the tools available to Codex.
- Direct shell execution of installed scripts must bind
  `CLAUDE_PLUGIN_ROOT` to the verified installed root. Hook environment
  variables do not automatically propagate to ordinary shell tools.
- Discovery and protocol tests establish packaging compatibility, not
  end-to-end execution of every autonomous workflow. Unsupported required
  gates must be reported rather than silently skipped.

## Sources

- [Codex plugin content verification](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/hooks/src/engine/plugin_trust.rs)
- [OpenAI plugin packaging](https://developers.openai.com/plugins/build/plugins)
- [Codex hooks](https://learn.chatgpt.com/docs/hooks)
- [Codex subagents](https://learn.chatgpt.com/docs/agent-configuration/subagents)
- [Codex skills](https://learn.chatgpt.com/docs/build-skills)
