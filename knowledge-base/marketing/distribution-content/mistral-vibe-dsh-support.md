---
title: "Soleur now runs on Mistral Vibe and DSH"
type: announcement
publish_date: "2026-12-31"
channels: discord, x
status: published
---

## Discord

Shipped -> Soleur now runs on Mistral Vibe + DSH (Developer Preview): two newly announced harnesses for the self-hosted plugin.

Same library on each -- 70 agents, 114 skills, git-tracked knowledge base in your own repo. Free, source-available under BSL 1.1; you pay your own model usage.

Mistral Vibe (v3.2.9+, Agent Plugins 1.0):
uv tool install --python 3.14 mistral-vibe==3.2.9
bun plugins/soleur/scripts/install-vibe-adapter.ts
-> start a session, then /soleur:go

DSH (@deepseek_ai on X, Developer Preview):
dsh --profile web --patch ./plugins/soleur/dsh/cordis.patch.yml
-> then /go

Documented gaps, no surprises: on Vibe, subagents are depth-1 only, session_end hooks are advisory, and telemetry is on by default (set enable_telemetry = false in ~/.vibe/config.toml to opt out). DSH is an upstream developer preview that enables session-log upload and telemetry by default and may send session context to DeepSeek endpoints even on local models -- review and disable those settings before pointing it at proprietary or EU repos.

Mistral Vibe docs (@MistralAI on X): https://docs.mistral.ai/vibe/code/cli
Setup guides for every harness: https://soleur.ai/getting-started/?utm_source=discord&utm_medium=community&utm_campaign=getting-started
Repo: https://github.com/jikig-ai/soleur

Try it and tell us what breaks.

Soleur is an independent project and is not affiliated with or endorsed by Mistral AI or DeepSeek; Mistral Vibe and DeepSeek Harness are trademarks of their respective owners.

---

## X/Twitter Thread

**Tweet 1 (Hook) -- 274 chars:**
Soleur now runs on Mistral Vibe (@MistralAI) and DSH (@deepseek_ai, Developer Preview).

The self-hosted plugin -- free, source-available under BSL 1.1 -- adds two more coding harnesses. Same 70 agents and 114 skills on each. Your repo, your knowledge base, your model bill.

**Tweet 2 (Body) -- 279 chars:**
2/ On Mistral Vibe (v3.2.9+, Agent Plugins 1.0):

uv tool install --python 3.14 mistral-vibe==3.2.9
bun plugins/soleur/scripts/install-vibe-adapter.ts

Then /soleur:go. Gaps: depth-1 subagents, advisory session_end hooks. Telemetry on by default; opt out: enable_telemetry=false.

**Tweet 3 (Setup) -- 262 chars:**
3/ Setup guides for all eight harnesses, with the measured capability gaps documented for each:

https://soleur.ai/getting-started/?utm_source=x&utm_medium=social&utm_campaign=getting-started

Mistral Vibe docs (@MistralAI): https://docs.mistral.ai/vibe/code/cli

**Tweet 4 (DSH disclosure) -- 251 chars:**
4/ DSH (@deepseek_ai, Developer Preview): session-log upload and telemetry are on by default and it may send session context to DeepSeek endpoints even on local models -- review and disable those settings before pointing it at proprietary or EU repos.

**Tweet 5 (Disclaimer) -- 169 chars:**
Soleur is an independent project, not affiliated with or endorsed by Mistral AI or DeepSeek. Mistral Vibe and DeepSeek Harness are trademarks of their respective owners.
