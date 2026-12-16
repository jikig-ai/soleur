# Contributing to Soleur

Thanks for your interest in contributing! Here's how to get started.

## Getting Started

Clone the repository and run the plugin locally:

```bash
git clone https://github.com/jikig-ai/soleur.git
cd soleur
claude --plugin-dir ./plugins/soleur
```

This loads the plugin directly without installation, so you can test changes immediately.

Skills resolve their scripts through the loader's plugin root (`${CLAUDE_PLUGIN_ROOT}`), not the working
directory, so a session only runs a worktree's edited scripts when it was started with
`claude --plugin-dir "$PWD/plugins/soleur"` from that worktree. The absolute root in any emitted command shows
which copy ran. Never start a session with `--plugin-dir` pointing at a checkout of a PR you did not author: every
gate the skills run, including the `--admin` merge gate, would then be that author's copy.

Harness setup below covers Codex and Grok next; OpenCode is at the end of this section. Claude Code is the
`--plugin-dir` flow above.

### Codex

For the [published Codex installation](knowledge-base/engineering/codex-onboarding.md), run
`bash scripts/setup-codex.sh --project-only` from this checkout to add the two repository
guards. The setup script also preserves a cached `soleur-codex` installation by default.

To develop the plugin itself, use a separate Codex home without the published
plugins. Run these commands from the repository or feature worktree root.

```bash
bash scripts/setup-codex.sh
codex
```

Review the project and plugin hooks in `/hooks`, then use `$soleur:go <intent>`.
After plugin edits, repeat `codex plugin add soleur@soleur` and start a new
session to refresh the local cache. Run `node scripts/codex-plugin-smoke.mjs`
to check actual discovery and approval state without model calls.
Run `bun scripts/test-codex-marketplace.ts` to exercise the published layout
with temporary Codex homes and a local Git remote.

With [Grok Build](https://docs.x.ai/build/overview), the same in-repo plugin loads automatically via the committed `.grok/config.toml` (project plugin path + Claude-compat hooks/MCP). From the repo root:

```bash
grok inspect   # verify soleur plugin, skills, and MCP servers are discovered
grok           # start an interactive session
```

Soleur is hook-heavy. Live CLI 1.0.29 has no `grok --trust` — do not invent one. Use `/hooks` in-session for the unified extensions modal. Unarmed hooks skip with `SOLEUR_HOOK_SKIP reason=untrusted-session`.

### Grok command naming

Grok and Claude use **different slash-command namespaces** for the same plugin:

| What | Claude Code | Grok Build |
|------|-------------|------------|
| Unified entry | `/soleur:go <intent>` | `/go <intent>` |
| Knowledge-base sync | `/soleur:sync` | `/sync` |
| Help | `/soleur:help` | `/help` |
| Workflow skills | Skill tool (`soleur:brainstorm`, etc.) | Slash commands (`/brainstorm`, `/one-shot`, …) |

Do **not** document `/soleur:go` for Grok sessions — use `/go`. Workflow routing must invoke registered skills (slash commands under Grok, Skill tool under Claude), not improvised steps. See `knowledge-base/engineering/grok-onboarding.md` and `plugins/soleur/lib/harness.ts`.

Before `git push` under Grok Build, run `bash plugins/soleur/scripts/grok-pre-push-gate.sh` from the repo root (local CI parity: `test-all.sh` + fast required checks + `grok-fidelity`). Do not push and wait for CI to fail.

**Grok agent compat:** Soleur agents are nested under `plugins/soleur/agents/**` (Claude recurses; Grok does not). After adding or renaming an agent, run `cd plugins/soleur && bun run scripts/sync-grok-agent-compat.ts` to refresh `.grok/agents/` stubs and `.claude-plugin/agents.manifest.json`.

### OpenCode

Install for branch work with an explicit `--target`, not the default:

```bash
bun plugins/soleur/scripts/install-opencode-adapter.ts --target /tmp/opencode-dev
bun plugins/soleur/scripts/install-opencode-adapter.ts --check --target /tmp/opencode-dev   # opencode-install ok
```

The default target is your live `~/.config/opencode`, and the installer removes attributed stale stubs without
prompting — so a run from a feature worktree silently repoints your real sessions at feature-branch code. Use
`--target` unless you mean that. `--check` writes nothing and reports `MISSING` against an empty directory, so
install first or you will read a false red. On failure, `MISSING` means a file is absent, `STALE` means its
content differs, and `EXTRA` means the installer would add a file `--check` did not expect.

**What is generated, and what is not.** Edit `plugins/soleur/opencode/plugin.ts` directly — it is a source file,
never generated. Never hand-edit the generated artifacts: `opencode/INSTRUCTIONS.md`, `agents/`, `commands/` and
`opencode.json`. Change `plugins/soleur/scripts/sync-opencode-adapter.ts` instead, then:

```bash
bun plugins/soleur/scripts/sync-opencode-adapter.ts          # regenerate
bun plugins/soleur/scripts/sync-opencode-adapter.ts --check  # opencode-adapter ok
```

**Re-install after any edit**, including a regeneration: `--check` only inspects the committed tree and
reports `MISSING` / `STALE` / `EXTRA`; it never refreshes an installed copy. After the checkout advances, the
next `/go` checks and refreshes a stale installed copy on the default config dir (then stops routing so you
restart OpenCode), or refresh by running `bun plugins/soleur/scripts/install-opencode-adapter.ts` **without**
`--check`; `opencode debug agents` lists the registered agent ids. A custom `--target` install must be
refreshed by re-running the installer for that target. Edited behaviour that "did nothing" is almost always
a stale install.

**No CI job regenerates this tree.** `--check` before pushing is the local check; the real-tree drift
assertion in `plugins/soleur/test/opencode-adapter-drift.test.ts` runs in CI and fails when the committed
stubs diverge from the canonical walk.

**Names are bare here.** Commands are `/go`, `/sync`, `/help`, `/version`; skill ids are bare (`plan`, not
`soleur:plan`); agents spawn by path id (`engineering/cto`). The full routing contract and the hook ledger are in
[`plugins/soleur/opencode/INSTRUCTIONS.md`](plugins/soleur/opencode/INSTRUCTIONS.md).

**The checkout must stay put.** The installed config points at this tree for skills, routing rules and the guard
scripts, so moving or renaming the checkout makes every guard fail closed (`guard-did-not-run`).

**Verify behaviour and record hook changes:**

```bash
cd plugins/soleur && bun test test/opencode-plugin.test.ts
```

A change to a hook's disposition or binding is part of the same PR — see
`.claude/hooks/opencode-dispositions.tsv`, whose legend defines every disposition.

**Degraded decisions are visible.** A shell call whose `workdir` cannot be correlated, or a runtime with no
`tool.execute.before` surface, is announced on stderr; set `SOLEUR_OPENCODE_EVENT_LOG=<path>` (the parent directory
must exist) to keep the durable TSV record. The log is off by default, and whether a given terminal surfaces plugin
stderr is not measured, so arm the log when you need certainty. A `workdir` that cannot be used produces a prompt
rather than an unchecked run.

**One gate is absent.** The operator-stage approval hook cannot be bound here (it needs a command rewrite and an
ask in the same decision), so a staged bootstrap `--apply` exits **75** rather than approving. Nothing is
approved silently.

## Contributor License Agreement

Before your first pull request can be merged, you must sign the [Individual Contributor License Agreement](https://soleur.ai/pages/legal/individual-cla.html) (CLA). The CLA bot will prompt you automatically on your first PR.

**How it works:** Comment `I have read the CLA Document and I hereby sign the CLA` on your first PR. The CLA bot records your signature and the check passes. That is the whole ask, and you only need to sign once.

**What does the CLA do?** You keep your copyright. Jikigai gets a license to use, distribute, and relicense your contribution -- this is needed because Soleur uses a [Business Source License](LICENSE) with dual licensing.

**If your employer owns your work** (common with full-time employment contracts), a [Corporate CLA](https://soleur.ai/pages/legal/corporate-cla.html) is also needed -- **and chasing it is the maintainer's job, not yours.** Do not hold your pull request back on it, and do not approach your employer's legal team yourself. Send us your employer's name at <legal@jikigai.com> and we will approach them; we aim to reply within **3 business days**. Email rather than the pull request thread, unless you would rather it were public -- the thread is world-readable and permanent, and who you work for is yours to disclose or not.

**What happens if that Corporate CLA is signed.** Once your employer executes one and names you under it, we publish an entry linking your GitHub account to that organisation in a public file in this repository (`apps/cla-evidence/roster/ccla-roster.json`). It carries no name, no email and no postal address -- but the account-to-employer association is itself personal data about you, it is created only at or after you sign the Individual CLA, and once written it is copied into every clone and fork and **cannot be erased**. [Section 0 of the Individual CLA](https://soleur.ai/pages/legal/individual-cla.html) is the full notice; it is worth reading before you sign rather than after.

One thing we do have to ask you, because signing says it on your behalf. Section 4(a) of the Individual CLA is a representation about your employer's position: that your employer has given you permission to contribute, **or** has waived its rights in this work, **or** has signed a Corporate CLA naming you as an Authorized Representative. Most contributors are already covered by the first. **If none of the three is true for you, or you are not sure, tell us at <legal@jikigai.com> instead of signing** -- you need not say why on the pull request. We will sort the Corporate CLA out first and come back to you. We would rather wait than have you make a statement that is not accurate.

While a Corporate CLA **of yours** is in flight, your pull request is reviewed and merged on its merits exactly as any other: that paperwork is what we owe your employer, not a task assigned to you, and the corporate side never gates your merge. None of this applies if you are contributing your own work on your own time; then the individual CLA is the whole ask.

**What one Corporate CLA covers.** No employer ever signs a second one -- but coverage runs through the list of Authorized Representatives held with it, not through the company as a whole. A colleague is covered once your employer adds them to that list (Corporate CLA [Section 5](https://soleur.ai/pages/legal/corporate-cla.html)), which is an email to <legal@jikigai.com> from the signatory, and again our job to chase rather than yours. Each colleague also signs the Individual CLA once, on their own first pull request.

### Before You Sign (Clean-Title Checklist)

Before commenting to sign the Individual CLA on your first pull request, confirm that:

- **Personal time & equipment (or cleared organization):** You are contributing on your own time and hardware using a personal GitHub account -- or your employer / university has waived IP rights, given permission, or executed a Corporate CLA naming you.
- **No third-party confidential code:** Your PR contains no confidential information, trade secrets, or proprietary code from any current or former employer.
- **Students & academic projects (*projets tuteurés* / *alternance*):** Confirm you are of legal age of majority (or have guardian authorization), that your school's project agreement authorizes contributing publicly under Soleur's Individual CLA (or that your school has executed a Corporate CLA), and that you are not using an *alternance* or internship employer's device, time, or code.
- **Voluntary, best-effort participation:** Public-repo contributions are voluntary and best-effort (picking up public issues/milestones creates no mandatory deadlines, employment relationship, pay, or equity unless separately agreed in writing).

## Submitting Changes

1. **Check existing issues** before starting work to avoid duplicates.
2. **Branch from `main`** with a descriptive branch name (e.g., `add-skill-x`, `fix-issue-123`).
3. **Write clear commit messages** using conventional prefixes: `feat:`, `fix:`, `docs:`, `chore:`.
4. **Open a pull request** referencing any related issues.

### Plugin changes

Changes to files under `plugins/soleur/` require:

- **PR body `## Changelog` section** -- describe what changed (CI uses this as the GitHub Release body)
- **`semver:patch|minor|major` label** -- CI bumps the version from the latest release tag at merge time
- **`README.md`** -- verify component counts and tables are accurate

Do NOT add a `version` key to `plugin.json` or to `marketplace.json`'s `plugins[]` entry. Neither carries one, and that is deliberate: `claude plugin update` compares version strings, and with no key the CLI records the plugin's commit SHA as its version, so the string changes with every commit and the update is detected. A constant version never changes, so the comparison always comes back equal -- the update short-circuits, reports "already at the latest version", and exits 0 having delivered nothing ([#7471](https://github.com/jikig-ai/soleur/issues/7471)). The same applies to the published distribution manifest in [`jikig-ai/soleur-marketplace`](https://github.com/jikig-ai/soleur-marketplace). Release versions live in git tags; a release publishes nothing to any manifest.

(`marketplace.json`'s **top-level** `version` is a different field -- the manifest-format version -- and stays.)

See the [plugin development guide](plugins/soleur/AGENTS.md) for the full checklist including skill compliance requirements.

## Code of Conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). By participating, you are expected to uphold this code.
