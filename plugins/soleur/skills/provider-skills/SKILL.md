---
name: provider-skills
description: "This skill should be used when working with official third-party cloud provider platforms (Cloudflare, AWS) via synced read-only skills."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# Provider Skills Router

Load up-to-date, read-only official third-party cloud provider skill documentation pinned in Soleur's provider lockfile (`providers.lock.json`).

> **Non-endorsement notice:** Third-party Cloudflare and AWS skills are upstream Apache-2.0 documentation by their respective authors — independent of and not endorsed by Cloudflare or Amazon Web Services. Provider packs are loaded strictly as read-only reference markdown (no upstream scripts, hooks, or feedback-filing directives).

## Supported Providers

| Provider ID | Upstream Repository | License | Covers |
|---|---|---|---|
| `cloudflare` | [cloudflare/skills](https://github.com/cloudflare/skills) | Apache-2.0 | Workers, Wrangler, `cf` CLI, Durable Objects, Agents SDK, Next.js/Frameworks on Cloudflare, Turnstile, Email, Sandbox, Web Perf, Cloudflare One (25 skills) |
| `aws-core` | [aws/agent-toolkit-for-aws](https://github.com/aws/agent-toolkit-for-aws) | Apache-2.0 | AWS Core (`plugins/aws-core`): CDK, CloudFormation, Lambda, ECS/Fargate, IAM, Bedrock, databases, observability, messaging, SDKs, billing, Well-Architected (29 skills) |

## Execution Flow

### Step 1: Identify Provider and Resolve Root

1. Determine the target provider (`cloudflare`, `aws-core`, or another ID declared in `providers.lock.json`) from the user's request or project config files (`wrangler.toml`, `wrangler.jsonc`, `cloudflare.config.ts`, `cdk.json`, `template.yaml`, `samconfig.toml`).
2. Locate the read-only hydrated provider pack directory:
   - **Hosted Concierge:** Check `/usr/local/share/soleur/providers/` first (image-baked, read-only, zero network egress). If absent on a deployment that predates image baking, inform the user clearly that the hosted image does not yet include baked provider packs and proceed with available MCP tools (`mcp.cloudflare.com`) or general knowledge.
   - **Local CLI harnesses:** Use `~/.soleur/providers/`. Read the pinned `commit_sha` for the provider from `providers.lock.json` inside the installed Soleur plugin root. Target directory is `<root>/<id>@<commit_sha>/`.

### Step 2: Hydrate on Demand (CLI Only)

If running on a local CLI harness and `<root>/<id>@<commit_sha>/.hydrated.json` does not exist, run the bundled zero-dependency hydrator (replacing `<plugin-root>` with the installed Soleur plugin root and `<provider-id>` with the matched ID):

```text
node "<plugin-root>/scripts/sync-providers.mjs" hydrate --provider <provider-id>
```

- Check stdout for `SOLEUR_PROVIDER_PACK_STATUS`.
- If `state=stale_warn` (>30 days) or `state=stale_posture` (>90 days), surface the staleness warning concisely before applying the guidance.
- If the machine is offline and `<root>/<id>@<commit_sha>/` is not cached locally, report that the pack requires one online hydration run (`sync-providers.mjs hydrate --provider <provider-id>`) and continue without crashing — never read an unverified or corrupt cache directory.

### Step 3: Load Only the Needed Reference Markdown

1. Discover available sub-skills inside the hydrated pack using `Glob` with an explicit `path` argument and a **relative** `pattern` (never pass an absolute `pattern`, which hosted sandboxes reject):
   - Example: `Glob` with `path: "<pack-dir>"` and `pattern: "**/SKILL.md"`
2. For `cloudflare`, read `<pack-dir>/skills/cloudflare/SKILL.md` first (Cloudflare's umbrella router) to select the exact product skill(s), then read only the matched `SKILL.md` and referenced `.md` files.
3. For `aws-core`, match the relevant directory under `<pack-dir>/plugins/aws-core/skills/<topic>/SKILL.md` and read only the needed skill and its linked markdown references.
4. Apply the retrieved guidance directly to the user's task. Do not execute upstream scripts, do not register upstream hooks, and do not file external feedback issues on vendor repositories.
