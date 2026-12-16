# ADR-215: Codex plugin reuses canonical Soleur components

- **Date:** 2026-09-11

## Status

Accepted.

## Context

The March Codex portability inventory predates Codex lifecycle hooks and the
current plugin loader. Soleur already has Claude and Grok adapters. Adding a
third harness must preserve one source of workflow and domain instructions.

## Decision

1. Add a Codex compatibility manifest beside the Claude manifest in the same
   plugin subtree, with a repository Codex marketplace pointing to that subtree.
2. Explicitly register the canonical skill directory and a second directory of
   thin wrappers for the three existing commands. The native 0.154.0 loader
   accepts multiple roots and names skills `soleur:<name>`.
3. Extend the existing harness adapter. Codex loads skills and delegates with
   canonical agent definition paths, inheriting its session model.
4. Reuse compatible bundled hook protocols. A Codex-only SessionStart hook
   provides tool mappings and the installed root. Repository configuration
   separately opts into rule loading and Bash guardrails.
5. Keep manifests versionless under repository policy. Native install accepts
   this and labels local installs `local`; reinstall refreshes the local cache.
6. Verify real discovery through Codex's app-server API without model calls.
   Unit tests cover routes, every agent ID, metadata parity, and installed paths.

## Consequences

Claude/Grok components and counts remain canonical. Codex exposes 98 skills
(95 canonical skills plus three command wrappers). MCP metadata is parity
tested rather than assumed.

Hook trust is explicit and cannot be conferred by installing the plugin.
The repository's Claude per-file Write/Edit gates are not imported into Codex:
`apply_patch` has a different payload. This initial repository setup is not
full hook parity. Generated custom agent definitions, automatic model-tier
translation, and a Claude Workflow interpreter are outside this change.
Revisit those when a concrete Codex workflow requires them.

> **Amended 2026-09-17 (#8233, ADR-224).** The replace-default semantics this
> ADR's §Verification records hold for **Codex** and not for Claude Code, whose
> `skills` key is additive to the default `skills/` scan. This ADR's own text is
> unchanged and its measurements stand; the qualification is added because the
> unqualified reading — "declaring a skills root replaces the default" — is false
> on two of the four harnesses this plugin now ships to. The harness-qualified
> placement rule and its guard live in ADR-224.

## Verification

The native smoke test checks the installed cache, not just source JSON.
It caught a real failure: a single custom skill root hid the canonical skills.
All 98 skills and six bundled hooks are discoverable with both roots declared.
This verifies discovery, not completion of all 95 workflows.

## Amendment 2026-12-14 — isolate the Codex hook package

[Codex checks the contents of the entire plugin that owns a hook](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/hooks/src/engine/plugin_trust.rs).
On the original install a change to a skill or a test invalidated all hook
approvals. A commit pin would also stop useful updates.

The `codex-marketplace` branch is built from the canonical tree on `main`.
The generated `soleur-codex` marketplace contains two versionless packages.
`soleur` retains the skill namespace, agent definitions and MCP bindings.
`soleur-hooks` owns the registrations, executable dependencies and injected
startup instructions. Keep helper dependencies in the builder's runtime list.
The approved bootstrap locates the sibling skills directory without sourcing
code or loading instructions from it. The original marketplace remains
available to existing users and to test a checkout.

The [verification workflow](../../../../.github/workflows/codex-marketplace.yml)
exercises a real Codex installation on the baseline and latest stable CLI
without model requests or publication credentials. On main, a separate job
rebuilds the package, checks the tested Git tree ID, and fast-forwards the
distribution branch. A failed verification leaves the previous build in place.
The generated branch has its own history. Each commit identifies its source
revision on main.

The [migration](../../codex-onboarding.md#migrate-an-existing-installation)
retains the old installation while the user reviews the new plugin identity.
Only Codex grants hook trust. A checksum on the skills side detects partially
refreshed pairs even if the old package still has valid approvals.
