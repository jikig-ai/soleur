# Soleur Project Overview

Soleur is a Company-as-a-Service platform providing development tools that compound engineering knowledge over time. Every problem solved makes the next one easier.

## Purpose

Transform feature development from ad-hoc coding into a structured, repeatable workflow. The platform captures learnings, patterns, and solutions in a knowledge base that grows with the project.

## Architecture

```mermaid
graph TB
    subgraph "User Interface"
        CLI[Claude Code CLI]
    end

    subgraph "Entry Points"
        GO["/soleur:go"]
        SY["/soleur:sync"]
        HLP["/soleur:help"]
    end

    subgraph "Workflow Skills"
        BS["brainstorm"]
        PL["plan"]
        WK["work"]
        RV["review"]
        CP["compound"]
    end

    subgraph "Components"
        AG[Agents]
        CM[Commands]
        SK[Skills]
    end

    subgraph "Knowledge Base"
        KB[knowledge-base/]
        CON[constitution.md]
        LN[learnings/]
        SP[specs/]
        BR[brainstorms/]
        PLA[plans/]
    end

    CLI --> GO --> BS --> PL --> WK --> RV --> CP
    SY --> KB

    BS --> AG
    PL --> AG
    WK --> AG
    RV --> AG

    CM --> SK
    SK --> AG

    CP --> LN
    BS --> BR
    PL --> PLA
```

## The Workflow

```
brainstorm --> plan --> work --> review --> compound
```

Workflow stages are skills, invocable directly or via `/soleur:go`:

| Phase | Skill | Purpose |
|-------|-------|---------|
| 1. Explore | `soleur:brainstorm` | Clarify requirements, explore approaches, make design decisions |
| 2. Plan | `soleur:plan` | Create structured implementation plans with research |
| 3. Execute | `soleur:work` | Implement systematically with incremental commits |
| 4. Review | `soleur:review` | Multi-agent code review before PR |
| 5. Learn | `soleur:compound` | Capture learnings for future work |

**Additional skill:** `soleur:one-shot` -- Full autonomous engineering workflow from plan to PR.

**Commands** (entry points only):

| Command | Purpose |
|---------|---------|
| `/soleur:go` | Unified entry point that routes to workflow skills |
| `/soleur:sync` | Populate knowledge-base from existing codebase |
| `/soleur:help` | List all available Soleur commands, agents, and skills |

**For existing codebases:** Run `/soleur:sync` first to populate knowledge-base with conventions.

## Components

| Component | Count | Description |
|-----------|-------|-------------|
| [Agents](./components/agents.md) | 67 | AI agents for specialized tasks |
| [Commands](./components/commands.md) | 4 | Slash commands for entry points |
| [Skills](./components/skills.md) | 105 | Specialized capabilities |
| [Knowledge Base](./components/knowledge-base.md) | 1 | Documentation system |
| [Web Platform](./components/web-platform.md) | 1 | Next.js Command Center app |

Each component has detailed documentation in [components/](./components/) covering its purpose, available items, usage patterns, and conventions. See individual component docs for full reference.

## Constitution

The [constitution](./constitution.md) defines project principles organized by domain (Code Style, Architecture, Testing, Proposals, Specs, Tasks). Each domain uses **Always/Never/Prefer** categories to express rules at different levels of strictness.

Workflow skills like plan and work read the constitution automatically to guide decisions. `/soleur:sync` discovers new conventions from the codebase and writes them as constitution rules. The compound skill promotes learnings to constitution principles when appropriate and monitors the always-loaded rule count to prevent governance bloat.

Rules enforced by PreToolUse hooks are annotated with `[hook-enforced: <script>]` to mark bidirectional traceability between prose rules and mechanical enforcement.

## Directory Structure

```
soleur/
  apps/                     # Standalone applications
  plugins/soleur/           # The Claude Code plugin
    agents/                 # AI agents by domain (60+ agents)
      engineering/          # review/, design/, discovery/, infra/, research/, workflow/
      finance/              # CFO, budget, revenue, reporting
      legal/                # CLO, compliance auditor, document generator
      marketing/            # CMO + 10 specialists
      operations/           # COO, ops advisor/research/provisioner
      product/              # CPO, business validator, competitive intel, design/
      sales/                # CRO, deal architect, outbound, pipeline
      support/              # CCO, community manager, ticket triage
    commands/               # Slash commands
    skills/                 # Specialized capabilities (105 skills)
    .claude-plugin/         # Plugin manifest
  docs/                     # Documentation and legal content
    legal/                  # Legal documents (ToS, privacy, GDPR, CLA)
  knowledge-base/           # Project documentation
    project/                # Project meta + feature lifecycle
      constitution.md       # Coding conventions
      brainstorms/          # Design explorations
      learnings/            # Documented solutions
      plans/                # Implementation plans
      specs/                # Feature specifications
  scripts/                  # Repo-level utility scripts
```

## Key Concepts

### Compounding Engineering

Every solved problem contributes to the knowledge base. Future similar problems reference past solutions instead of being solved from scratch.

### Agent Hierarchy

Agents are organized by domain first, then by function. Each business domain has a domain leader (C-level agent) that orchestrates specialists:

- **Engineering** (31): CTO + review, design, discovery, infra, research, workflow agents
- **Finance** (4): CFO + budget, revenue, reporting agents
- **Legal** (3): CLO + compliance auditor, document generator
- **Marketing** (12): CMO + brand, SEO, content, conversion, paid, pricing, retention agents
- **Operations** (5): COO + ops advisor, research, provisioner
- **Product** (5): CPO + business validator, competitive intel, spec flow, UX design
- **Sales** (4): CRO + deal architect, outbound, pipeline
- **Support** (3): CCO + community manager, ticket triage

### Knowledge-Base Lifecycle

Knowledge artifacts follow a lifecycle: **create** during brainstorm/plan, **use** during work/review, **consolidate** into project docs during compound, and **archive** to `*/archive/` directories after the feature ships. The project documentation (constitution.md, component docs, README.md) serves as the single source of truth -- individual brainstorms, plans, and specs are working documents that get archived once their insights are distilled.

### Merged Is Not Production-Enabled

A merged engine adapter is not a production-enabled provider. Hosted OpenCode remains flag-off and synthetic-only until route-specific qualification and shared production gates pass. Stage-1 PR B adds the constrained atomic non-secret model-config writer (`opencode-model-config.ts`), deterministic network-free validation decoy (`opencode-broker-decoy.ts`), synthetic `opencode-openrouter-byok` `UNVERIFIED` route, legacy Claude injection exclusion (`LEGACY_EXCLUDED_SERVICE_ENV_VARS`), and pure-leaf `rolloutHidden` Connected Services UI guard (`CONNECTED_SERVICES_UI_PROVIDERS`, CTO T46). Reuse its route-configuration, sandbox/egress, settings, and route-decision audit interfaces rather than creating provider-specific custody or telemetry stacks; legacy env-shape tenant-credential leasing (`opencode-credential-provider.ts`) is custody/synthetic comparison evidence only, and production provider enablement uses broker-only validation and decryption over the reviewed `opencode.broker.v1` boundary. See [Web Platform](./components/web-platform.md) and [ADR-349](../engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md).

### Convention Over Configuration

Paths follow predictable patterns:

- Feature branches: `feat-<name>`
- Specs: `knowledge-base/project/specs/feat-<name>/`
- Worktrees: `.worktrees/feat-<name>/`

## Quick Start

```bash
# Install the plugin
claude plugin install soleur@soleur-marketplace

# For existing projects, sync first
/soleur:sync

# Start the workflow
/soleur:go <feature idea>
```

## See Also

- [Constitution](./constitution.md) - Project principles (Always/Never/Prefer rules by domain)
- [Agents](./components/agents.md) - AI agent categories and usage
- [Commands](./components/commands.md) - Slash command reference
- [Skills](./components/skills.md) - Specialized capabilities
- [Knowledge Base](./components/knowledge-base.md) - Documentation system structure
- [Web Platform](./components/web-platform.md) - Next.js Command Center app
- [Plugin README](../../plugins/soleur/README.md) - Full component reference
- [Installation](../../README.md) - Setup instructions
