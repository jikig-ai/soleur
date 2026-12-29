---
title: "feat(engineering): complete session-retrospective-compound child issues — triage agent, fail-closed redaction gate, cross-harness session-end trigger, and proposal queue (#12532)"
type: feat
date: 2026-11-28
slug: feat-session-retrospective-compound-children
branch: feat-one-shot-12532-retrospective-children
issue: 12532
closes: [12532, 12575, 12576, 12577, 12578]
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(engineering): complete session-retrospective-compound child issues (#12532, #12575, #12576, #12577, #12578)

## Enhancement Summary

**Deepened on:** 2026-11-28
**Sections enhanced:** 9 (Overview, Research Insights, Research Reconciliation, Technical Considerations, Implementation Phases, User-Brand Impact, Observability, Guard Contract, Test Plan & Acceptance Criteria)
**Research agents used:** sequential inline execution on OpenCode depth-1 planning subagent (`Reviewed-Coverage: sequential-fallback` — no independent subagent fan-out was claimed or spawned per `knowledge-base/project/learnings/2026-10-28-one-shot-on-opencode-depth-1-harness-adaptations.md`).

### Key Improvements

1. **Test-suite registration & orphan-linter reconciliation (D5):** Discovered via `scripts/test-all.sh:91-99` and `scripts/lint-orphan-test-suites.sh:94` that `SUITE_GLOBS` auto-discovers `'plugins/soleur/skills/*/test/*.test.sh'` and explicitly excludes `'plugins/soleur/skills/*/scripts/*.test.sh'`. Placing the bash suites at `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` and `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (and running `python3 scripts/regenerate-shard-manifest.py --incremental --write`) prevents an immediate `lint-orphan-test-suites.sh` CI failure.
2. **Lifecycle `SKILL.md` byte-ceiling arithmetic (TR1):** Measured `plugins/soleur/skills/one-shot/SKILL.md` (`51,557` bytes vs `52,000` ceiling; `443` bytes spare) and `plugins/soleur/skills/ship/SKILL.md` (`273,886` bytes vs `273,955` ceiling; `69` bytes spare). Prescribed an explicit 341-byte rationale trim on unpinned `plugins/soleur/skills/ship/SKILL.md:2983` before adding the 160-byte Step 3.95 retrospective hook so both files stay `>= 200` bytes below their merge-base ceilings in `plugins/soleur/test/skill-body-budget.json`.
3. **Closed-vocabulary `SOLEUR_*` telemetry sentinel compliance (TR2):** Verified via `apps/web-platform/test/git-lock-marker-telemetry.test.ts:344-385` that every `echo "SOLEUR_..."` or `printf 'SOLEUR_...'` in `plugins/soleur/skills/*/scripts/*.sh` must belong to `MARKER_RE` in `apps/web-platform/server/git-lock-marker-telemetry.ts`. All scripts under `plugins/soleur/skills/session-retrospective-compound/scripts/` therefore use lowercase diagnostic prefixes (`retrospective-redact:`, `triage-session:`, `proposal-queue:`), matching `run-health-emit.sh`.
4. **Two-stage ADR-095 fail-closed redaction gate (#12576):** Upgraded `retrospective-redact.sh` from a 6-pattern `sed -i -E` stub to a POSIX-portable Python scrubber followed by mandatory post-scrub verification via `plugins/soleur/skills/incident/scripts/redact-engine.py` (NFKC normalization, invisible/control/bidi category stripping, Cyrillic/Greek confusable folding, bounded whitespace-reflow re-scan, base64/hex/percent decode re-scan, and headerless-PEM DER private-key detection).
5. **Marker-free Claude Code Stop hook integration (#12577):** Designed `maybe_trigger_retrospective` in `plugins/soleur/hooks/stop-hook.sh` to run only on true session-exit paths, honour `stop_hook_active: true` from stdin JSON (blocking at most once per stop-chain with zero on-disk marker files, mirroring `unkept-promise-hook.sh:178`), leave the keep-alive JSON block at lines 456-467 untouched (preserving `ralph-loop.test.sh` `rb3_mut` mutation rows), and avoid file redirections so `stop-hook.sh`'s `fixture-relative-assert.baseline.txt` count stays at `3`.

### New Considerations Discovered

- **`forensics-proposal` GitHub label pre-creation:** Live probe `gh label list --limit 200 | grep -E "^forensics-proposal\b"` confirmed `forensics-proposal` does not yet exist on the repository. Both `session-retrospective-compound/SKILL.md` and `proposal-queue.sh` must pre-create it idempotently (`gh label create forensics-proposal --color 1D76DB --description "New-component proposal surfaced by session-retrospective-compound forensics" 2>/dev/null || true`) and pass `--milestone "Post-MVP / Later"` before any `gh issue create`.
- **`fixture-relative-assert.baseline.txt` drawdown:** `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` currently carries `1` row in `plugins/soleur/test/fixture-relative-assert.baseline.txt` (line 415, from `mv "$TMP" "$OUTPUT"` on line 46). Replacing that bash `mv` with Python atomic `os.replace` drops the script's site count from `1` to `0`, requiring `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline` in the same commit.
- **Deepen-plan gate verification (Phases 4.4–4.13):**
  - Phase 4.4 (Precedent-Diff): Side-by-side comparison included against `plugins/soleur/skills/launch-check/scripts/lib/redact-gate.sh` and `plugins/soleur/scripts/run-health-emit.sh`.
  - Phase 4.45 (Verify-the-Negative & Self-Audit): All negative claims (`NEVER`, `MUST NOT`, `cannot leak`) verified against concrete enforcement code paths.
  - Phase 4.5 / 4.55 (Network-Outage / Downtime & Cutover): Skip (no SSH, Terraform, DDL, or serving-host changes).
  - Phase 4.6 (User-Brand Impact): Pass (`single-user incident` threshold with non-boilerplate artifact/vector enumeration and `requires_cpo_signoff: true`).
  - Phase 4.7 (Observability): Pass (all 5 YAML fields populated, no `ssh`, allowlisted `bash` probe verb, `< 1s` execution inside the 15s sandbox cap, matchable literal `"ok"`).
  - Phase 4.8 (PAT-Shaped Variable Halt): Pass (0 matches).
  - Phase 4.9 (UI-Wireframe Artifact Halt): Skip (0 UI-surface files).
  - Phase 4.10 (Encryption Posture Halt): Skip (no new persistent cloud/DB store or cross-component network connection; `.soleur/retrospective-proposals/` is an ephemeral local gitignored working directory on the operator's existing checkout).
  - Phase 4.11 (Guard Contract Halt): Pass (`python3 scripts/lint-guard-contract.py` verified green across both Guard entries).
  - Phase 4.12 (Scope Check Halt): Pass (exactly 1 unfenced `## Scope Check` section; all asks mapped; provenance cited; `Recommendation: single PR`).
  - Phase 4.13 (Task-Design Halt): Skip (no new `.github/workflows/*.yml`, Inngest function, `CHECK_REGISTRY` entry, `pg_cron`, or daemon).

## Overview

Complete the four open child issues of parent epic #12532 (`session-retrospective-compound`) — **#12575** (cheap-tier triage agent & calibrated warrant decision), **#12576** (fail-closed ADR-095 redaction gate across all proposal output surfaces), **#12577** (cross-harness session-end trigger across Claude Code Stop hook, pipeline final steps, and manual invocation), and **#12578** (proposal queue storage under `.soleur/retrospective-proposals/` with `soleur:heal-skill` approval flow, `soleur:eval-harness` classifier gating, and append-only audit trail) — so that `soleur:session-retrospective-compound` is end-to-end functional and all five issues (#12532, #12575, #12576, #12577, #12578) close in a single PR.

## Research Insights

### Premise Validation

Verified live on 2026-11-28:

1. **Cited GitHub issues and PRs:**
   - `#12532` (`feat(engineering): session-end retrospective skill — fresh-context transcript analysis for workflow/agent/skill improvements`): `OPEN`.
   - `#12573` (`feat: instrument one-shot/test-fix-loop to emit run_health.json + phase_prompts/ (Phase 1 prereq)`): `CLOSED` by merged PR `#12996` (`mergedAt: 2026-11-28T00:16:17Z`, commit `0e500bd2e6`).
   - `#12574` (`feat: create fresh-context forensic analysis agent for session-retrospective-compound`): `CLOSED` by merged PR `#12649` (`mergedAt: 2026-11-11T17:44:28Z`).
   - `#12575` (`feat: create triage agent (cheap tier) for session analysis warrant decision`): `OPEN`, `closedByPullRequestsReferences: []`.
   - `#12576` (`feat: implement fail-closed redaction gate for proposal output`): `OPEN`, `closedByPullRequestsReferences: []`.
   - `#12577` (`feat: implement cross-harness session-end trigger (Stop hook + pipeline final-step + manual)`): `OPEN`, `closedByPullRequestsReferences: []`.
   - `#12578` (`feat: design proposal queue storage + heal-skill/eval-harness integration`): `OPEN`, `closedByPullRequestsReferences: []`.
   - `#12565` (`WIP: feat-12532-degraded-run-forensics`): `MERGED` (`2026-11-11T17:33:39Z`, commit `aae21955e6`), which landed the initial stubs for `SKILL.md`, `retrospective-redact.sh`, and `session-retrospective-analyst.md`.
2. **Collision pre-check (`collision-precheck.sh`):**
   - Ran `bash /data/git-repositories/jikig-ai/soleur/plugins/soleur/scripts/collision-precheck.sh` for `12532`, `12575`, `12576`, `12577`, and `12578`.
   - The only open PR returned for `12532` is PR `#13126` (`headRefName: feat-one-shot-12532-retrospective-children`), which is this branch's own draft PR vehicle. Zero open PRs matched `12575`, `12576`, `12577`, or `12578`.
   - Foreign `test-all.sh` process `pid 1282508` was observed in sibling worktree `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-12528-feature-decomposition` (unrelated scope).
3. **ADR corpus check:**
   - **ADR-053 / ADR-110 (Model Selection Policy):** `plugins/soleur/agents/engineering/research/*` agents are pinned to `model: haiku` (cheap floor tier) with written justification in the agent body; judgment reviewers (`plugins/soleur/agents/engineering/review/session-forensics-analyst.md`) use `model: inherit`. Our two-tier design (`session-retrospective-analyst` on `model: haiku` for triage; `session-forensics-analyst` on `model: inherit` for deep analysis) complies with ADR-053.
   - **ADR-095 (Redaction Hardening):** `plugins/soleur/skills/incident/scripts/redact-engine.py` is the canonical fail-closed redaction detector (`0` = clean, `1` = redaction needed / oversize synthetic HIGH, `2` = cannot-evaluate). Reusing `redact-engine.py` as the post-scrub verifier in `retrospective-redact.sh` satisfies ADR-095 without duplicating normalization logic.
   - **ADR-179 (Read-Surface Plugin-Root Anchoring):** `plugins/soleur/skills/one-shot/references/run-health-schema.md` carries the Read-surface notice (`W4a`) and is linked via `${CLAUDE_PLUGIN_ROOT}` from `one-shot/SKILL.md` and `test-fix-loop/SKILL.md` (`W4b`).
   - **ADR-226 (Canonical Component Naming):** All agent-read prose in `plugins/soleur/{skills,agents,commands}/` must reference skills as `soleur:<name>` and agents by full registry ID `soleur:<domain>:<func>:<name>`.
   - **ADR-240 (Checked-In Shard Assignment):** Adding any `*.test.sh` discovered by `scripts/test-all.sh` requires regenerating `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` via `python3 scripts/regenerate-shard-manifest.py --incremental --write`.

### Property List (Phase 0.6b)

1. **P1 (Cheap, calibrated triage — #12575):** Before any expensive judgment-tier forensic agent runs, a deterministic helper (`triage-session.sh`) and cheap-tier agent (`soleur:engineering:research:session-retrospective-analyst`, `model: haiku`) evaluate five calibrated signals (`run_health_non_clean`, `operator_correction`, `tool_failure`, `abandoned_approach`, `long_duration`) and emit `WARRANTS_DEEP_ANALYSIS: true|false`, `SIGNALS_MATCHED`, and `RATIONALE`.
2. **P2 (Fail-closed proposal scrubbing — #12576):** Every proposal output surface (`file`, `issue`, `learning`, `glossary`) is scrubbed of secrets, credentials, URLs with userinfo, bearer headers, and PII in Python and then verified clean by ADR-095 `redact-engine.py`; any residual match, obfuscated/encoded secret, symlink, binary byte, oversize input, or tool error aborts persistence with non-zero exit and zero destination bytes written.
3. **P3 (Marker-free cross-harness triggers — #12577):** Claude Code auto-triggers at true session end via `plugins/soleur/hooks/stop-hook.sh` (using stdin `stop_hook_active` so no on-disk marker files are written), all harnesses trigger at pipeline completion/degraded exit (`soleur:one-shot`, `soleur:test-fix-loop`, `soleur:ship`), and all harnesses support manual `soleur:session-retrospective-compound` invocation with `Reviewed-Coverage: sequential-fallback` disclosure in cloud/depth-1 environments.
4. **P4 (Approval-gated & eval-gated proposal queue — #12578):** Proposals are persisted as `pending-operator` items under gitignored `.soleur/retrospective-proposals/` with an append-only scrubbed `audit.jsonl`, previewed with `soleur:heal-skill` before/after diffs, never auto-applied under `--headless`, and blocked from approval when targeting a classifier file in `plugins/soleur/skills/eval-harness/gated-skills.json` unless an `"accept": true` eval-gate verdict is supplied.

### Cut List

- **On-disk Stop-hook session marker files → P3:** Cut. `unkept-promise-hook.sh:25-41` proved on-disk Stop-hook counters cause cross-run state leakage and symlink/hardlink hazards; Claude Code's runtime `stop_hook_active: true` field in stdin JSON already bounds Stop blocks to once per stop-chain with zero disk state.
- **Duplicate NFKC / base64 / DER decoder inside `retrospective-redact.sh` → P2:** Cut. `plugins/soleur/skills/incident/scripts/redact-engine.py` already implements the ADR-095 normalization and decode pipeline; invoking `redact-engine.py` as the post-scrub verification gate reuses the canonical authority directly.
- **Registering a new agent file for triage → P1:** Cut. `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` is already registered in `agents.manifest.json` (count = 69 in `plugins/soleur/lib/agent-registry.ts:16`) and has generated OpenCode/Cursor/Grok stubs; completing its body in-place preserves all manifest and parity invariants.

### Local Repo Research & Relevant File Paths

- `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md:1-36` — registered cheap-tier (`model: haiku`) triage analyst stub. Frontmatter is already synced into `plugins/soleur/.claude-plugin/agents.manifest.json:98-103`, `plugins/soleur/opencode/agents/engineering/research/session-retrospective-analyst.md`, and `plugins/soleur/cursor/agents/soleur-engineering-research-session-retrospective-analyst.md`.
- `plugins/soleur/agents/engineering/review/session-forensics-analyst.md:1-110` — completed judgment-tier (`model: inherit`) deep forensic analyst from #12574 (PR #12649). Consumes `transcript`, optional `run_health`, `phase_prompts`, and `context`; emits 13 structured sections tagged `pending-operator`.
- `plugins/soleur/scripts/run-health-emit.sh:1-333` — completed run-health emitter from #12573 (PR #12996). Writes `.soleur/runs/<run-id>/run_health.json` (`schema_version: 1`, `status`, `sealed`, `started_at`, `completed_at`, `phases[]`, `errors[]`, `goto_count`, `tally_show`, `reviewed_coverage`, `seats_summary`) and `phase_prompts/<phase>.md` (`*.attempt-<N>.md`).
- `plugins/soleur/skills/session-retrospective-compound/SKILL.md:1-63` — skill stub. Currently uses non-canonical `engineering/research/session-retrospective-analyst` on line 39 and lacks concrete invocation instructions for `triage-session.sh`, `session-forensics-analyst`, `retrospective-redact.sh`, `proposal-queue.sh`, cloud mode, and `forensics-proposal` issue creation.
- `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh:1-51` — redaction stub. Uses `sed -i -E` and currently contributes `1` site to `plugins/soleur/test/fixture-relative-assert.baseline.txt:415`.
- `plugins/soleur/skills/incident/scripts/redact-engine.py:1-412` — ADR-095 hardened redaction engine (`0` = clean, `1` = redaction needed, `2` = cannot-evaluate).
- `plugins/soleur/skills/eval-harness/gated-skills.json:1-34` & `plugins/soleur/skills/eval-harness/scripts/eval-gate.cjs` — registry of 4 gated classifier blocks (`go-routing`, `ticket-triage`, `lane-inference`, `incident-threshold`).
- `plugins/soleur/hooks/stop-hook.sh:1-467` & `plugins/soleur/test/ralph-loop.test.sh:1-1365` — Claude Code Stop hook and its 210-assertion test suite (including `RL-B3` mutation tests at lines 1320-1360).
- `plugins/soleur/test/skill-body-budget.json:1-15` — merge-base byte ceilings enforced by `scripts/lint-skill-body-budget.py`: `one-shot` = `52,000` (current `51,557`, `443` spare); `ship` = `273,955` (current `273,886`, `69` spare).
- `plugins/soleur/test/components.test.ts:22` — `SKILL_DESCRIPTION_WORD_BUDGET = 2490` (current cumulative word count `2469`, `21` words headroom). We do NOT edit `session-retrospective-compound/SKILL.md`'s frontmatter `description:`, so description word usage stays at `2469/2490`.

### Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-11-20-run-health-emit-must-seal-with-a-real-call.md` — guard every value-taking CLI flag with `[[ $# -ge 2 ]]` before `shift 2`; register an `EXIT` trap on every `mktemp -d` allocation even in `--discover` arms (`scripts/lint-trap-tempfile-ownership.py`); keep `one-shot/SKILL.md` under its 52,000-byte ceiling by placing detailed bash blocks in `plugins/soleur/skills/one-shot/references/run-health-schema.md`.
- `knowledge-base/project/learnings/2026-10-28-one-shot-on-opencode-depth-1-harness-adaptations.md` — depth-1 subagents cannot spawn further subagents; sequential-fallback execution must disclose `Reviewed-Coverage: sequential-fallback`, and negative regex guards require synthetic positive controls in the same test suite.
- `knowledge-base/project/learnings/2026-11-27-extending-read-surface-references-across-lifecycle-skills-hits-w4-and-byte-ceilings.md` — keep `${CLAUDE_PLUGIN_ROOT}` links inside `SKILL.md` files (or Read-surface docs carrying the W4a notice like `run-health-schema.md`) and budget `SKILL.md` edits to leave `>= 50` bytes spare below `skill-body-budget.json`.
- `knowledge-base/project/learnings/2026-10-07-a-guard-pr-added-an-unregistered-marker-and-resumed-fix-agents-stalled-on-a-status-line.md` — never emit unregistered `SOLEUR_*` sentinels from `plugins/soleur/skills/*/scripts/*.sh` (scanned by `apps/web-platform/test/git-lock-marker-telemetry.test.ts`).
- `knowledge-base/project/learnings/2026-10-21-one-regen-gap-three-committed-state-reds.md` — regenerate `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `plugins/soleur/test/fixture-relative-assert.baseline.txt` in the same commit as the script/test changes.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality | Plan Response |
|---|---|---|
| #12575: "Create triage agent definition" | `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` already exists on `main` (from PR #12565) with `model: haiku` and is registered in `agents.manifest.json` (`EXPECTED_SOLEUR_AGENT_COUNT = 69`), OpenCode, Cursor, and Grok stubs, but its body is a 36-line stub that conflates triage and proposal generation | Keep the frontmatter unchanged (preserving all manifests and agent counts); rewrite the body as the dedicated Tier-1 triage analyst with ADR-053 `model: haiku` justification, calibrated 5-signal rubric, `WARRANTS_DEEP_ANALYSIS: true\|false` output contract, and handoff to `soleur:engineering:review:session-forensics-analyst`, backed by `scripts/triage-session.sh` |
| #12576 / task brief: unit test path `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.test.sh` and `scripts/proposal-queue.test.sh` | `scripts/test-all.sh:91-99` (`SUITE_GLOBS`) auto-discovers `'plugins/soleur/skills/*/test/*.test.sh'` and explicitly refuses `skills/*/scripts/*.test.sh`; `scripts/lint-orphan-test-suites.sh` fails CI if any tracked `*.test.sh` lives under `skills/*/scripts/` | Place the registered test suites at `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` and `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (matching all 59 existing skill test suites) and register their shard weights via `regenerate-shard-manifest.py --incremental --write` |
| #12577: "Pipeline skills (`one-shot`, `test-fix-loop`, `ship`) updated to invoke retrospective as final step" | `one-shot/SKILL.md` has `443` bytes spare under its `52,000` ceiling and `ship/SKILL.md` has only `69` bytes spare under its `273,955` ceiling (`plugins/soleur/test/skill-body-budget.json`) | Trim 341 bytes of unpinned historical rationale at `ship/SKILL.md:2983` before adding Step 3.95 (~160 bytes), add a compact pointer in `one-shot/SKILL.md` with the fenced invocation in `one-shot/references/run-health-schema.md`, and add the final-step call in `test-fix-loop/SKILL.md` |
| #12532 / `SKILL.md`: file new-component proposals with `--label forensics-proposal` | `gh label list --limit 200` shows `forensics-proposal` does not exist yet on GitHub, and `.claude/hooks/guardrails.sh` requires `--milestone` on every `gh issue create` | Pre-create `forensics-proposal` idempotently (`gh label create forensics-proposal ... 2>/dev/null \|\| true`) and include `--milestone "Post-MVP / Later"` in `proposal-queue.sh` and `session-retrospective-compound/SKILL.md` |

## Problem Statement / Motivation

When an autonomous pipeline (`soleur:one-shot`, `soleur:test-fix-loop`, `soleur:ship`) or interactive session encounters retries, tool errors, operator corrections, or budget caps, `soleur:compound` relies on the executing context's self-report — the very context that experienced compaction or made the error. Epic #12532 introduced `soleur:session-retrospective-compound` to mine raw transcripts and sealed `run_health.json` ledgers via a fresh-context analyst. While PR #12996 (#12573) wired `run-health-emit.sh` and PR #12649 (#12574) created `soleur:engineering:review:session-forensics-analyst`, the four operational pillars remain incomplete:

1. Without calibrated cheap triage (#12575), running judgment-tier deep forensics on every trivial session wastes tokens, while lacking a deterministic signal evaluator makes warrant decisions non-reproducible.
2. Without a fail-closed ADR-095 redaction gate (#12576), persisting proposals derived from raw transcripts creates an unredacted credential/PII retention surface across local files, learning docs, and GitHub issues.
3. Without cross-harness triggers (#12577), the retrospective never fires automatically at Claude Code session exit or pipeline completion.
4. Without a proposal queue and `soleur:heal-skill` / `soleur:eval-harness` integration (#12578), proposals lack a durable `pending-operator` store, diff preview, classifier eval-gate protection, and approval audit trail.

## Proposed Solution

1. **Phase 1 — Fail-Closed Redaction Gate (#12576):** Rewrite `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` as a POSIX-portable bash + Python two-stage gate that (a) refuses symlinks, missing/empty/unreadable files, NUL-byte binary files, and inputs `> REDACT_MAX_INPUT_BYTES` (1 MiB default), (b) scrubs secrets, tokens, URL credentials, bearer headers, vendor env vars, emails, IPv4s, UUIDs, Linear image URLs, and 40-char Cloudflare tokens in Python, (c) runs `plugins/soleur/skills/incident/scripts/redact-engine.py` on the scrubbed temp file to fail closed on any surviving or encoded/homoglyph/DER-key secret, (d) validates surface-specific invariants for `--mode file|issue|learning|glossary`, and (e) writes output atomically in Python using `O_NOFOLLOW` + `os.replace`.
2. **Phase 2 — Triage Agent & Calibrated Warrant Helper (#12575):** Create `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` to deterministically evaluate `run_health.json`, `phase_prompts/`, and transcript files against five calibrated signal thresholds (`run_health_non_clean`, `operator_correction >= 1`, `tool_failure >= 2`, `abandoned_approach >= 1`, `long_duration > 1800s`), and complete `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` (keeping frontmatter intact) with the ADR-053 `model: haiku` justification, signal threshold table, and `WARRANTS_DEEP_ANALYSIS` / `SIGNALS_MATCHED` / `RATIONALE` output contract.
3. **Phase 3 — Proposal Queue Storage + `soleur:heal-skill` & `soleur:eval-harness` Integration (#12578):** Create `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` managing `.soleur/retrospective-proposals/<id>.md` and `.soleur/retrospective-proposals/audit.jsonl`. Every `enqueue` and `decide` call scrubs inputs through `retrospective-redact.sh` first, tags proposals targeting any `source_file` in `plugins/soleur/skills/eval-harness/gated-skills.json` with `eval_gate_required: true`, formats `show --id <id>` previews matching `soleur:heal-skill` Step 4, blocks `--auto-apply` and unattended `--headless` approvals, and blocks `decide --decision approve` on `eval_gate_required: true` proposals unless `--eval-verdict-file` contains `"accept": true`.
4. **Phase 4 — Cross-Harness Session-End Trigger & `SKILL.md` Completion (#12577):** Update `plugins/soleur/hooks/stop-hook.sh` to invoke `maybe_trigger_retrospective` on true session-exit paths (honouring `stop_hook_active: true` with zero disk marker files), update `plugins/soleur/skills/one-shot/SKILL.md` + `plugins/soleur/skills/one-shot/references/run-health-schema.md`, `plugins/soleur/skills/test-fix-loop/SKILL.md`, and `plugins/soleur/skills/ship/SKILL.md` (with the 341-byte trim at line 2983) to invoke `soleur:session-retrospective-compound` at run exit, and complete `plugins/soleur/skills/session-retrospective-compound/SKILL.md` with canonical component IDs, markdown-linked scripts, and cloud-mode sequential fallback disclosure.
5. **Phase 5 — ATDD Test Suites, Shard Manifest Regen & Baseline Sync:** Author `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` and `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (covering redaction, fail-closed modes, triage thresholds, Stop-hook trigger, proposal queue lifecycle, `eval-harness` gating, and mutation rows), run `python3 scripts/regenerate-shard-manifest.py --incremental --write`, and regenerate `plugins/soleur/test/fixture-relative-assert.baseline.txt` via `--write-baseline`.

## Technical Considerations

### Attack Surface Enumeration (for security-sensitive proposal persistence)

1. **Ways transcript secrets/PII can reach disk or GitHub:**
   - Direct proposal body write to `.soleur/retrospective-proposals/<id>.md`
   - Audit log append to `.soleur/retrospective-proposals/audit.jsonl` (via proposal title or operator decision rationale)
   - New-component issue filing via `gh issue create --label forensics-proposal`
   - Learning doc draft for `knowledge-base/project/learnings/`
   - Glossary entry draft for `knowledge-base/project/glossary.md`
   - Diagnostic stdout/stderr lines emitted when redaction fails
2. **Chokepoint enforcement:**
   - Every persistence surface in `session-retrospective-compound` and `proposal-queue.sh` routes through `retrospective-redact.sh` (which runs Python scrub + ADR-095 `redact-engine.py` verification before writing any output file).
   - On failure (`rc != 0`), `retrospective-redact.sh` removes its scratch file, never touches the destination path, and emits only the pattern class name (or `redact-engine.py`'s `<=4-prefix***<=4-suffix` meta-redacted finding), never the raw token.
   - Symlinked input paths, symlinked output paths, and symlinked queue directories are refused (`-L` check + `os.O_NOFOLLOW`) so an attacker-planted symlink in a repository cannot redirect writes or read arbitrary host files.

### Precedent-Diff Gate (Phase 4.4 — Redaction Gate & Atomic File Write)

| Dimension | Precedent 1: `plugins/soleur/skills/launch-check/scripts/lib/redact-gate.sh` | Precedent 2: `plugins/soleur/scripts/run-health-emit.sh` | This Plan: `retrospective-redact.sh` + `proposal-queue.sh` |
|---|---|---|---|
| **Pre-write redaction verifier** | Runs `plugins/soleur/skills/incident/scripts/redact-sentinel.sh` (`redact-engine.py`) + `gitleaks detect` in a scratch dir; aborts on `rc != 0` | Scrubs inline `SECRET_RE` on error strings | Scrubs 20+ secret/PII/URL/Bearer classes in Python, then runs `plugins/soleur/skills/incident/scripts/redact-engine.py` on the scrubbed temp file; aborts fail-closed if `redact-engine.py` exits non-zero (`1` or `2`) |
| **Atomic write & symlink refusal** | Subshell `mktemp -d` with `EXIT` trap; `cp` + `cmp -s` + `chmod 644` + `mv -f` | Refuses `os.path.islink`; writes `os.open(tmp, O_WRONLY\|O_CREAT\|O_EXCL\|O_NOFOLLOW, 0o600)` + `os.replace(tmp, dest)` | Refuses `-L` on input, output, and queue-dir; writes via Python `os.open(tmp, O_WRONLY\|O_CREAT\|O_EXCL\|O_NOFOLLOW, 0o600)` + `os.replace(tmp, dest)` in the destination directory (zero bash `mv` sites in `fixture-scan.py`) |
| **Fail-closed vs fail-open** | Fail-closed (`exit 1` on redaction hit, `exit 2` on scanner error) | Fail-open (`exit 0` on telemetry write failure so pipelines never abort on telemetry) | `retrospective-redact.sh` and `proposal-queue.sh` are **fail-closed** (`exit 1` on redaction/gate rejection, `exit 2` on invalid/unreadable/symlink/missing-tool input); `triage-session.sh` and `stop-hook.sh`'s retrospective trigger degrade fail-open on missing transcripts so session exit is never wedged |

### Lifecycle `SKILL.md` Byte-Ceiling Budget (Phase 1.8 & Sharp Edge #12821)

Measured on 2026-11-28 against `plugins/soleur/test/skill-body-budget.json`:

| File | Current Bytes (`wc -c`) | Ceiling (`skill-body-budget.json`) | Planned Trim | Planned Addition | Projected Post-Edit Bytes | Projected Spare (`>= 50` req) |
|---|---|---|---|---|---|---|
| `plugins/soleur/skills/one-shot/SKILL.md` | `51,557` | `52,000` | `0` | `+140` (extend `run-health-emit` pointer to include post-seal retrospective step in `run-health-schema.md`) | `~51,697` | `~303` bytes |
| `plugins/soleur/skills/ship/SKILL.md` | `273,886` | `273,955` | `-341` (condense unpinned historical rationale at line 2983) | `+165` (add Step 3.95 post-seal session-retrospective-compound invocation before Step 4 cleanup) | `~273,710` | `~245` bytes |
| `plugins/soleur/skills/test-fix-loop/SKILL.md` | `21,060` | not in ceiling map | `0` | `+185` (invoke `soleur:session-retrospective-compound` after `run-health-emit.sh --seal`) | `~21,245` | unconstrained |
| `plugins/soleur/skills/session-retrospective-compound/SKILL.md` | `3,731` | not in ceiling map | `0` | `+3,800` (complete 5-phase workflow, canonical IDs, cloud mode, script links) | `~7,531` | unconstrained |

**Skill description word budget (`plugins/soleur/test/components.test.ts:22`):** `SKILL_DESCRIPTION_WORD_BUDGET = 2490`, current total = `2469` words (`21` words headroom). No `SKILL.md` frontmatter `description:` is modified by this plan, so headroom remains `21` words.

## Implementation Phases

### Phase 1: Fail-Closed Redaction Gate (`#12576`)

1. **Rewrite `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh`:**
   - Support both legacy positional arguments (`retrospective-redact.sh <input-file> [output-file]`) and structured flags (`--input <path>`, `--output <path>`, `--mode <file|issue|learning|glossary>`, `--check-only`, `--discover`).
   - Guard all value-taking flags with `[[ $# -ge 2 ]] || { echo "retrospective-redact: $1 requires a value" >&2; exit 2; }` before `shift 2`.
   - **Pre-flight checks (exit 2 on failure):**
     - Verify `python3` and `plugins/soleur/skills/incident/scripts/redact-engine.py` exist and are readable.
     - Refuse missing input, non-regular file (`[[ ! -f "$INPUT" ]]`), symlink input (`[[ -L "$INPUT" ]]`), unreadable input (`[[ ! -r "$INPUT" ]]`), or empty input (`[[ ! -s "$INPUT" ]]`).
     - When `$OUTPUT` is provided, refuse symlink output (`[[ -L "$OUTPUT" ]]`) or symlink parent directory.
   - **Stage 1 — Python deterministic scrub pass (`--check-only` skips substitution and runs verification directly):**
     - Read raw bytes; if `len(raw) == 0` or `b"\x00" in raw` (binary file), exit 2 (`retrospective-redact: binary or empty input refused`).
     - If `len(raw) > MAX` (`REDACT_MAX_INPUT_BYTES`, default `1048576`), exit 1 (`retrospective-redact: input exceeds max byte cap`).
     - Scrub all 20+ secret and PII classes to `[REDACTED]` (or `[linear-image: REDACTED]` for `uploads.linear.app` URLs):
       - PEM private key blocks (`-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----`) and standalone PEM headers (`-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----`)
       - Doppler tokens (`\bdp\.(?:st|pt|ct|sa|scim|audit)\.[A-Za-z0-9._-]{16,}`)
       - Anthropic API keys (`\bsk-ant-[A-Za-z0-9_-]{20,}\b`)
       - Soleur BYOK keys (`\bsk-soleur-[A-Za-z0-9_-]{16,}\b`)
       - OpenAI keys (`\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}\b`)
       - GitHub PATs / app tokens (`\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9._~+/=-]{16,}|\bgithub_pat_[A-Za-z0-9._~+/=-]{16,}`)
       - Stripe keys, webhook secrets, accounts, and object IDs (`\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b`, `\bwhsec_[A-Za-z0-9]{16,}\b`, `\bacct_[A-Za-z0-9]{16,}\b`, `\b(?:cus|pi|seti|sub|in)_[A-Za-z0-9]{14,}\b`)
       - Supabase PATs and keys (`\bsbp_[A-Za-z0-9]{20,}\b`, `\b(?:sb_secret|sb_publishable)_[A-Za-z0-9]{20,}\b`)
       - JWTs (`\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}`)
       - Slack tokens and webhooks (`\bxox[baprsce]-[A-Za-z0-9-]{10,}`, `https://hooks\.slack\.com/services/T[A-Z0-9]+/[A-Z0-9]+/[A-Za-z0-9_-]{24,}`)
       - Discord webhooks (`https://(?:canary\.|ptb\.)?discord(?:app)?\.com/api/webhooks/[0-9]{17,20}/[A-Za-z0-9_-]{60,}`)
       - Resend keys (`\bre_[A-Za-z0-9]{8,}_[A-Za-z0-9]{20,}\b`)
       - Sentry auth tokens (`\bsntr(?:ys|yu)_[A-Za-z0-9_-]{40,}\b`)
       - AWS access key IDs (`\bAKIA[0-9A-Z]{16}\b`)
       - URLs with embedded credentials (`(?i)\b(?:postgres(?:ql)?(?:\+[a-z0-9_]+)?|mysql|mongodb(?:\+srv)?|redis(?:s)?|https?|ftp)://[^:/\s]+:[^/\s]+@[A-Za-z0-9.-]+`)
       - Authorization / Bearer headers (`(?i)(?:Authorization:\s*(?:Bearer|Basic|Token)\s+|Bearer\s+)[A-Za-z0-9._~+/=-]{16,}`)
       - Vendor environment variable assignments (`\b(?:DOPPLER|SENTRY|STRIPE|SUPABASE|OPENAI|ANTHROPIC|GITHUB|VERCEL|CLOUDFLARE|HETZNER|FLAGSMITH|RESEND|TAILSCALE)_[A-Z_]+=\S+`)
       - Generic secret assignments (`(?i)\b(?:api[_-]?key|access[_-]?key|secret|token|auth|password|passwd|pwd|cred)[\s'"]*[:=][\s'"]*([A-Za-z0-9_-]{16,})`)
       - Linear signed upload URLs (`https://uploads\.linear\.app/[^\s)"'>]+`)
       - Email addresses (`\b[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,255}\.[A-Za-z]{2,}\b`)
       - IPv4 addresses (`\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b`)
       - UUIDs (`\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b`)
       - Cloudflare 40-char high-entropy tokens (`(?<![A-Za-z0-9_+/=-])[A-Za-z0-9_-]{40}(?![A-Za-z0-9_+/=-])` when containing both `[A-Z]` and `[0-9]`)
     - **Surface-mode transformations & validations (`--mode`):**
       - `issue`: additionally scrubs `@[A-Za-z0-9_-]+` user mentions outside backtick code spans to `@[redacted-user]` so `gh issue create` never notifies arbitrary GitHub users.
       - `learning`: verifies the scrubbed text starts with YAML frontmatter (`---\n...\n---\n`); if missing or corrupted, fails closed (`exit 1`).
       - `glossary`: verifies the scrubbed text contains a bold term heading (`**<Term>**:`) or pointer structure; if missing, fails closed (`exit 1`).
       - `file`: default mode for proposal queue files and JSONL records.
   - **Stage 2 — Fail-closed post-scrub verification via ADR-095 `redact-engine.py`:**
     - Write the candidate scrubbed text to a `0600` temp file inside a private scratch directory (`mktemp -d` with `EXIT` trap).
     - Execute `python3 "$REDACT_ENGINE" "$SCRATCH_FILE"`.
     - If `redact-engine.py` exits `1` (e.g., an obfuscated base64/hex/percent-encoded secret, zero-width/confusable-split token, or headerless-PEM DER key survived) or `2` (engine error), print `retrospective-redact: post-scrub verification failed` to stderr, delete the scratch directory, leave `$OUTPUT` untouched, and exit `1` (or `2` on engine error).
   - **Stage 3 — Atomic output emission in Python:**
     - If `$OUTPUT` is set, write atomically in Python via `os.open(tmp_dest, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)` + `os.chmod(tmp_dest, 0o644)` + `os.replace(tmp_dest, output_path)`. If `$OUTPUT` is omitted, print the verified scrubbed text to stdout.
   - **`--discover` self-test mode:**
     - Runs an in-memory/temp-dir check verifying (a) a clean fixture exits 0, (b) a synthesized secret fixture is scrubbed and passes `redact-engine.py` verification, and (c) an un-scrubbable base64-encoded secret in `--check-only` mode fails closed with exit 1 and writes no destination file; prints `ok` on stdout and exits 0.

### Phase 2: Triage Agent (`model: haiku`) & Calibrated Warrant Decision (`#12575`)

1. **Create `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`:**
   - CLI contract:
     ```bash
     triage-session.sh [--run-dir <dir>] [--run-health <path>] [--transcript <path>] \
                       [--session-state <path>] [--duration-threshold-sec <N>] \
                       [--tool-failure-threshold <N>] [--discover]
     ```
   - Evaluates the five calibrated signals deterministically in Python:
     1. `run_health_non_clean`: `run_health.json` exists and has `status in ("failed", "budget-capped")`, `len(errors) >= 1`, `goto_count >= 1`, `reviewed_coverage == "degraded"`, or `seats_summary.escalated >= 1`.
     2. `operator_correction`: transcript contains `>= 1` operator correction pattern (case-insensitive match on operator turn markers / correction phrases such as `OPERATOR_CORRECTION:`, `that's wrong`, `do not`, `stop and`, `revert that`, `wrong file`, `you missed`, or `user_correction: true`).
     3. `tool_failure`: transcript contains `>= TOOL_FAILURE_THRESHOLD` (default `2`) tool/command failure markers (`Exit code: [1-9]`, `permission.rejected`, `PreToolUse.*deny`, `SOLEUR_FLOOR_HALT`, `[FAIL]`, `ERROR:`).
     4. `abandoned_approach`: `<run-dir>/phase_prompts/` contains any `*.attempt-[2-9]*.md` retry file, `session-state.md` contains `verb: goto`, or transcript contains `git reset --hard` / `ABANDONED_APPROACH:`.
     5. `long_duration`: `completed_at - started_at` in `run_health.json` (or transcript start/end ISO timestamps) exceeds `DURATION_THRESHOLD_SEC` (default `1800`s = 30m).
   - Output contract (stdout):
     ```text
     WARRANTS_DEEP_ANALYSIS: true|false
     SIGNALS_MATCHED: <comma-separated signal names or none>
     RATIONALE: <one-line calibrated summary with observed counts>
     ```
   - Supports `--discover` (runs a self-test on a clean `run_health.json` expecting `WARRANTS_DEEP_ANALYSIS: false` and a degraded `run_health.json` expecting `WARRANTS_DEEP_ANALYSIS: true`, then prints `ok`).
2. **Complete `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md`:**
   - Keep YAML frontmatter (`name: session-retrospective-analyst`, `description: ...`, `model: haiku`) **byte-identical** so `plugins/soleur/.claude-plugin/agents.manifest.json` and OpenCode/Cursor/Grok stubs need zero regeneration.
   - Expand the body to define:
     - **Model Tier Justification (ADR-053 / ADR-110):** Explicit rationale explaining why Tier-1 triage is pinned to `model: haiku` (bounded classification over pre-extracted `triage-session.sh` signals and transcript headers; deep judgment work is delegated to `soleur:engineering:review:session-forensics-analyst` on `model: inherit`).
     - **Calibrated Signal Threshold Table:** Exact thresholds for `run_health_non_clean`, `operator_correction` (`>= 1`), `tool_failure` (`>= 2`), `abandoned_approach` (`>= 1`), and `long_duration` (`> 1800s`).
     - **Strict Output Contract:** `WARRANTS_DEEP_ANALYSIS: true|false`, `SIGNALS_MATCHED: ...`, `RATIONALE: ...`.
     - **Fresh-Context & Cloud-Mode Rules:** Operate strictly on provided transcript/run-health paths with zero conversation history; in Devin Cloud or depth-1 subagent fallback, run sequentially inline with `Reviewed-Coverage: sequential-fallback`.

### Phase 3: Proposal Queue Storage + `soleur:heal-skill` & `soleur:eval-harness` Integration (`#12578`)

1. **Create `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh`:**
   - Default storage directory: `.soleur/retrospective-proposals` (gitignored via `.soleur/` in `.gitignore`; overridable via `--queue-dir <dir>` or `RETROSPECTIVE_QUEUE_DIR`).
   - Refuse symlinked `--queue-dir` (`[[ -L "$QUEUE_DIR" ]]`).
   - Subcommands:
     - `enqueue --id <id> --category <workflow|agent|skill|rule|operator-guidance|new-component|learning|glossary|test> --title <title> [--target-file <repo-rel-path>] [--run-id <id>] [--reviewed-coverage <full|sequential-fallback>] --body-file <path> [--queue-dir <dir>]`:
       - Rejects invalid `--id` tokens (must match `^[A-Za-z0-9._-]+$`, no `..` or `/`).
       - Rejects `--auto-apply` (or any status other than `pending-operator`) fail-closed (`exit 1`).
       - Maps `--category` to redaction surface mode (`new-component` → `issue`, `learning` → `learning`, `glossary` → `glossary`, all others → `file`) and runs `bash "$DIR/retrospective-redact.sh" --mode "$MODE" --input "$BODY_FILE" --output "$SCRUBBED_BODY"`. If `retrospective-redact.sh` exits non-zero, aborts immediately (`exit 1`) leaving no file in `$QUEUE_DIR`.
       - Checks `--target-file` against `plugins/soleur/skills/eval-harness/gated-skills.json`: if `source_file` matches, sets `eval_gate_required: true` and `eval_target: <target>`; else `eval_gate_required: false` and `eval_target: none`.
       - Writes `$QUEUE_DIR/<id>.md` atomically with YAML frontmatter (`id`, `status: pending-operator`, `category`, `title`, `target_file`, `run_id`, `eval_gate_required`, `eval_target`, `reviewed_coverage`, `created_at`) followed by the scrubbed body (formatted with `soleur:heal-skill` Step 4 sections: `**Target:**`, `**Issue discovered:**`, `**Current:**`, `**Proposed:**`, `**Verification:**`).
       - Appends a scrubbed JSON record (`event: "enqueued"`, `from_status: "none"`, `to_status: "pending-operator"`) to `$QUEUE_DIR/audit.jsonl`.
     - `list [--status <pending-operator|approved|rejected|all>] [--queue-dir <dir>] [--json]`:
       - Outputs proposals filtered by status in tabular or JSON array format.
     - `show --id <id> [--queue-dir <dir>]`:
       - Renders the proposal's frontmatter, `soleur:heal-skill`-compatible diff preview, and `eval_gate_required` notice.
     - `decide --id <id> --decision <approve|reject> --rationale <text> [--eval-verdict-file <path>] [--queue-dir <dir>]`:
       - **Headless / auto-apply prohibition:** If `HEADLESS_MODE=true` or `--headless` is active and `--decision approve` is requested, refuses fail-closed (`exit 1`, `proposal-queue: approval refused in headless mode — pending-operator items require interactive operator approval`).
       - **Eval-harness classifier gate:** Reads `eval_gate_required` from `$QUEUE_DIR/<id>.md`. If `eval_gate_required: true` and `--decision approve`:
         - Requires `--eval-verdict-file <path>` to be a readable regular file whose JSON payload has `"accept": true` (the output shape of `node plugins/soleur/skills/eval-harness/scripts/eval-gate.cjs`).
         - If `--eval-verdict-file` is missing, unreadable, or `"accept"` is not `true`, refuses fail-closed (`exit 1`, `proposal-queue: eval-harness gate required for gated classifier target`) and leaves `status: pending-operator`.
       - Scrubs `--rationale` through `retrospective-redact.sh` (fails closed if `--rationale` contains un-scrubbable secret material).
       - Atomically updates `$QUEUE_DIR/<id>.md` frontmatter (`status: approved` or `status: rejected`, `decided_at`, `decision_rationale`) and appends an immutable audit row to `$QUEUE_DIR/audit.jsonl`.
     - `--discover`:
       - Runs a hermetic self-test in a temp directory (`mktemp -d` with `EXIT` trap) exercising `enqueue`, `eval_gate_required: true` detection on `plugins/soleur/commands/go.md`, refusal of unvalidated `approve`, approval with `"accept": true` verdict, and `audit.jsonl` verification; prints `ok` and exits 0.

### Phase 4: Cross-Harness Session-End Trigger & `SKILL.md` Completion (`#12577`)

1. **Update `plugins/soleur/hooks/stop-hook.sh` (Claude Code session-end trigger):**
   - Add a lazy stdin reader (`read_hook_input_once() { if [[ -z "${HOOK_INPUT_READ:-}" ]]; then HOOK_INPUT=$(cat); HOOK_INPUT_READ=1; fi; }`) and helper function `maybe_trigger_retrospective()` near the top of `stop-hook.sh` (using ZERO file redirections `>` or `mv`/`cp`/`rm` so `fixture-relative-assert.baseline.txt` count for `stop-hook.sh` stays at `3`):
     - Returns immediately (`return 0`) if `SOLEUR_DISABLE_RETROSPECTIVE_STOP_HOOK=1`.
     - Calls `read_hook_input_once`; checks `jq -r '.stop_hook_active // false'`. If `true`, returns `0` immediately (loop safety: never blocks twice, zero disk marker files).
     - Verifies `[[ -f "$SCRIPT_DIR/../skills/session-retrospective-compound/scripts/triage-session.sh" ]] || return 0` (so isolated mutant trees like `ralph-loop.test.sh` `rb3_tree` that symlink only `scripts/` fail open cleanly).
     - Extracts `TRANSCRIPT_PATH=$(jq -r '.transcript_path // empty')` from `$HOOK_INPUT` and checks for `SOLEUR_RETROSPECTIVE_RUN_DIR` (or the newest sealed `run_health.json` under `$PROJECT_ROOT/.soleur/runs/` when `SOLEUR_RETROSPECTIVE_ON_STOP=1` or `TRANSCRIPT_PATH` is non-empty).
     - If neither a readable `TRANSCRIPT_PATH` nor an armed `SOLEUR_RETROSPECTIVE_RUN_DIR` is present (which is the case for all 210 existing `ralph-loop.test.sh` tests!), returns `0` silently with zero stdout/stderr.
     - Invokes `bash "$SCRIPT_DIR/../skills/session-retrospective-compound/scripts/triage-session.sh"` with the available `--transcript` and/or `--run-health` args.
     - If output contains `WARRANTS_DEEP_ANALYSIS: true`:
       - Emits `printf 'session-retrospective: WARRANTS_DEEP_ANALYSIS=true (%s)\n' "$SIGNALS" >&2`.
       - When `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`, emits `jq -n` Stop-hook block JSON (`decision: "block"`, `reason: "Session-end retrospective triage flagged deep analysis warranted (...). Invoke soleur:session-retrospective-compound before ending the session."`, `systemMessage: "session-retrospective-compound: deep analysis warranted"`).
   - Call `maybe_trigger_retrospective` on the true session-exit paths (when `[[ ! -f "$RALPH_STATE_FILE" ]]` at line 69, or right after removing `$RALPH_STATE_FILE` on completion promise / max-iterations / stuck / budget-capped termination). Leave the bottom keep-alive JSON block (lines 450-467) untouched.
2. **Update `plugins/soleur/skills/one-shot/SKILL.md` and `plugins/soleur/skills/one-shot/references/run-health-schema.md`:**
   - In `plugins/soleur/skills/one-shot/SKILL.md:139`, update the single-line pointer inside `<!-- run-health-emit:start -->` to:
     `**Run health & retrospective.** After step 0d and on every return path, read [run-health-schema.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/run-health-schema.md) and run its `bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-health-emit.sh"` lines (including `--seal`), then invoke `soleur:session-retrospective-compound` on the sealed `$RUN_DIR`.` (+96 bytes; total `~51,653` bytes, `347` bytes below `52,000` ceiling).
   - In `plugins/soleur/skills/one-shot/references/run-health-schema.md`, append the post-seal `soleur:session-retrospective-compound` invocation step (`triage-session.sh --run-dir "$RUN_DIR"` → invoke `soleur:session-retrospective-compound` when `WARRANTS_DEEP_ANALYSIS: true` or on degraded exit). Keep all existing `run-health-emit.test.sh` pinned lines intact!
3. **Update `plugins/soleur/skills/test-fix-loop/SKILL.md`:**
   - At the end of `## Run Health Emission` (after line 41's `--seal` fence), add the final-step retrospective trigger: after sealing `run_health.json`, run `bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/triage-session.sh" --run-dir "$RUN_DIR"` and invoke `soleur:session-retrospective-compound` when `WARRANTS_DEEP_ANALYSIS: true` (or whenever `RUN_HEALTH_STATUS` is `failed` or `budget-capped`). Keep all existing `run-health-emit.test.sh` pinned lines verbatim.
4. **Update `plugins/soleur/skills/ship/SKILL.md`:**
   - Trim line 2983 (`**Why this matters:** In the 2026-03-28 session, migration 010_tag_and_route.sql...` — 432 bytes, unpinned by any test) to `**Why:** 2026-03-28 (\`010_tag_and_route.sql\` unapplied) and #1375 (left as manual todo).` (91 bytes, saving 341 bytes).
   - Add Step `3.95. **Session-end retrospective (#12532).**` right after Step 3.9 (before Step 4 worktree cleanup): invoke `soleur:session-retrospective-compound` (running `triage-session.sh` first; deep analysis only when warranted; pending-operator proposals only, never auto-applied). Verify `wc -c plugins/soleur/skills/ship/SKILL.md` is `<= 273,900` (ceiling `273,955`).
5. **Complete `plugins/soleur/skills/session-retrospective-compound/SKILL.md`:**
   - Keep frontmatter `name:` and `description:` unchanged.
   - Add `<!-- soleur-cloud-mode:start -->` block for Devin Cloud sequential-fallback parity.
   - Replace non-canonical `engineering/research/session-retrospective-analyst` with `soleur:engineering:research:session-retrospective-analyst` and `soleur:engineering:review:session-forensics-analyst`.
   - Link scripts via markdown links: `[scripts/triage-session.sh](./scripts/triage-session.sh)`, `[scripts/retrospective-redact.sh](./scripts/retrospective-redact.sh)`, and `[scripts/proposal-queue.sh](./scripts/proposal-queue.sh)` (zero bare backtick `scripts/...` references per `components.test.ts`).
   - Document all 5 phases:
     - Phase 0: Setup & Cloud-Mode Detection (`cloud-detect.sh`; `Reviewed-Coverage: sequential-fallback` when subagents unavailable).
     - Phase 1: Deterministic & Cheap-Tier Triage (`triage-session.sh` + `soleur:engineering:research:session-retrospective-analyst`). If `WARRANTS_DEEP_ANALYSIS: false`, report clean exit and stop.
     - Phase 2: Fresh-Context Deep Forensic Analysis (`soleur:engineering:review:session-forensics-analyst` with raw transcript + optional `run_health.json` + `phase_prompts/`).
     - Phase 3: Fail-Closed Redaction Gate & Proposal Queue Persistence (`retrospective-redact.sh` + `proposal-queue.sh enqueue`; pre-create `forensics-proposal` label + `--milestone "Post-MVP / Later"` before any operator-approved issue creation).
     - Phase 4: Operator Review Surface (`proposal-queue.sh list` / `show` / `decide` matching `soleur:heal-skill` diff preview and `soleur:eval-harness` classifier gate; never auto-apply even under `--headless`).

### Phase 5: ATDD Tests, Shard Manifest Regen & Baseline Sync

1. **Create `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`:**
   - Includes `instrument_self_test` and exact pass-count pin (`[[ "$passes" -eq N ]] && [[ "$fails" -eq 0 ]]`, matching `run-health-emit.test.sh`).
   - Tests all secret/PII pattern families (Doppler, Anthropic, OpenAI, Soleur BYOK, GitHub PAT, Stripe, Supabase, JWT, Slack, Discord, Resend, Sentry, AWS AKIA, postgres/https URL credentials, Bearer headers, vendor env vars, emails, IPv4, UUID, Linear URLs, Cloudflare 40-char tokens) using runtime-assembled synthesized tokens (`cq-test-fixtures-synthesized-only`).
   - Tests fail-closed behavior on: missing input, empty input, symlink input, symlink output, binary/NUL-byte input, oversize input (`> REDACT_MAX_INPUT_BYTES`), un-scrubbable base64-encoded secret caught by Stage 2 `redact-engine.py`, zero-width character split secret caught by Stage 2 `redact-engine.py`, and simulated `redact-engine.py` non-zero failure.
   - Tests `--mode file|issue|learning|glossary` (including `@username` scrubbing in `issue` mode, frontmatter integrity in `learning` mode, pointer integrity in `glossary` mode) and `--discover`.
   - Includes Guard 1 mutation rows (mutating a sandbox copy of `retrospective-redact.sh` to bypass `redact-engine.py`, bypass empty/binary check, and allow a second secret after a first scrubbed one).
2. **Create `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`:**
   - Includes `instrument_self_test` and exact pass-count pin.
   - Tests `triage-session.sh` across all 5 calibrated signals (`run_health_non_clean`, `operator_correction`, `tool_failure`, `abandoned_approach`, `long_duration`), clean baseline (`WARRANTS_DEEP_ANALYSIS: false`), and `--discover`.
   - Tests `stop-hook.sh` session-end retrospective trigger: (a) clean session / no transcript exits 0 silently, (b) degraded session with `transcript_path` emits `session-retrospective: WARRANTS_DEEP_ANALYSIS=true` and blocks once when `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`, (c) `stop_hook_active: true` exits 0 without blocking or creating marker files.
   - Tests `proposal-queue.sh`: `enqueue` scrubs secrets via `retrospective-redact.sh`, refuses un-scrubbable secrets fail-closed with no file written, sets `eval_gate_required: true` for targets in `gated-skills.json` (`plugins/soleur/commands/go.md`, `plugins/soleur/agents/support/ticket-triage.md`) and `false` for non-gated targets, formats `show` with `soleur:heal-skill` preview headers, refuses `--auto-apply` and `HEADLESS_MODE=true` approval, refuses `approve` on `eval_gate_required: true` without `"accept": true` verdict JSON, succeeds with valid verdict JSON, and appends scrubbed records to `audit.jsonl`.
   - Includes Guard 2 mutation rows (mutating a sandbox copy of `proposal-queue.sh` to skip `retrospective-redact.sh`, skip `eval_gate_required` verification, and allow `HEADLESS_MODE=true` approval).
3. **Regenerate committed baselines and shard manifests:**
   - Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` so `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` include `retrospective-redact.test.sh` and `proposal-queue.test.sh`.
   - Run `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline` so `plugins/soleur/test/fixture-relative-assert.baseline.txt` shrinks by 1 row (`retrospective-redact.sh` dropping from `1` site to `0` sites, while all new scripts and test suites have `0` relative/dir-operand sites).
   - Register `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` and `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` in `PROMOTED_FILES` in `scripts/guard-vacuity-floor.test.sh` (or verify `bash scripts/guard-vacuity-floor.test.sh` passes) since `plugins/soleur/skills/[^/]+/test/` is in `DEFERRED_DIRS`.

## Files to Create

- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`
- `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh`
- `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`
- `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`

## Files to Edit

- `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh`
- `plugins/soleur/skills/session-retrospective-compound/SKILL.md`
- `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md`
- `plugins/soleur/hooks/stop-hook.sh`
- `plugins/soleur/skills/one-shot/SKILL.md`
- `plugins/soleur/skills/one-shot/references/run-health-schema.md`
- `plugins/soleur/skills/test-fix-loop/SKILL.md`
- `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`
- `scripts/suite-durations.tsv`
- `scripts/suite-shard-legs.tsv`

## Open Code-Review Overlap

None. Queried all open `code-review`-labeled issues (`gh issue list --label code-review --state open --json number,title,body --limit 200`) on 2026-11-28 against every path in `## Files to Create` and `## Files to Edit` via standalone `jq --arg path`; zero matches.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - **Artifact 1 (`retrospective-redact.sh` / `proposal-queue.sh`):** A retrospective proposal file under `.soleur/retrospective-proposals/`, a learning note under `knowledge-base/project/learnings/`, or a `forensics-proposal` GitHub issue created via `gh issue create` retains raw session credentials, API keys, database passwords, or customer PII from the raw transcript because the scrubber missed an obfuscated/encoded token or failed open.
  - **Artifact 2 (`proposal-queue.sh` approval & `eval-harness` gate):** An unattended `--headless` run auto-applies an unreviewed prompt mutation to a core skill or classifier (`plugins/soleur/commands/go.md`, `plugins/soleur/agents/support/ticket-triage.md`), degrading routing or triage accuracy across every subsequent user session.
  - **Artifact 3 (`plugins/soleur/hooks/stop-hook.sh`):** A defective Stop-hook trigger either wedges the operator's Claude Code session in an infinite stop-block loop or breaks active ralph-loop iterations.
- **If this leaks, the user's data and workflow are exposed via:**
  - **Vector 1:** Unredacted proposal markdown files or `audit.jsonl` entries on disk or committed learning/glossary artifacts reaching git history.
  - **Vector 2:** Public or repo-visible GitHub issue bodies filed with `--label forensics-proposal` carrying raw transcript secrets or external `@username` pings.
  - **Vector 3:** Stdout/stderr diagnostic lines echoing the matched secret literal during a redaction failure instead of a redacted class name.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single leaked credential or PII string persisted from a raw session transcript into a proposal artifact or GitHub issue, or a single unapproved mutation of a routing classifier, breaches trust for that user immediately (`single-user incident`, matching the parent spec `knowledge-base/project/specs/feat-12532-degraded-run-forensics/spec.md:3`). `requires_cpo_signoff: true` is set in frontmatter and `soleur:engineering:review:user-impact-reviewer` will run at review time.

## Observability

```yaml
liveness_signal:
  what: "retrospective-redact.sh --discover verifies the redaction gate, triage-session.sh --discover, and proposal-queue.sh --discover in a temp sandbox and prints ok"
  cadence: "per retrospective invocation, CI test-scripts shard run, and preflight Check 10 probe execution"
  alert_target: "stderr lines prefixed retrospective-redact:, triage-session:, or proposal-queue: with non-zero exit on fail-closed gates"
  configured_in: "plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh"

error_reporting:
  destination: "stdout/stderr structured prefixes (retrospective-redact:, triage-session:, proposal-queue:) and .soleur/retrospective-proposals/audit.jsonl"
  fail_loud: "retrospective-redact.sh and proposal-queue.sh exit non-zero (1 on redaction/gate rejection, 2 on invalid/unreadable/symlink input) and write zero destination bytes"

failure_modes:
  - mode: "residual or encoded secret survives Stage-1 regex scrub in proposal output"
    detection: "Layer 7 (cli-stdout-artifact): Stage-2 ADR-095 redact-engine.py check exits 1; retrospective-redact.sh deletes temp output and emits retrospective-redact: post-scrub verification failed alongside durable refusal audit record; CI test-scripts shard surfaces failures in Layer 6 (workflow run log)"
    alert_route: "Layer 7 (cli-stdout-artifact) and Layer 6 (workflow run log): proposal-queue.sh aborts enqueue with non-zero exit and writes no proposal file under .soleur/retrospective-proposals/"
  - mode: "proposal targets a gated classifier skill in gated-skills.json without an accept:true eval-gate verdict"
    detection: "Layer 7 (cli-stdout-artifact): proposal-queue.sh decide --decision approve inspects eval_gate_required in <queue-dir>/<id>.md and --eval-verdict-file, exits 1 with proposal-queue: eval-harness gate required, and leaves durable status: pending-operator in <queue-dir>/<id>.md; CI test-scripts shard surfaces failures in Layer 6 (workflow run log)"
    alert_route: "Layer 7 (cli-stdout-artifact): operator terminal / calling skill receives non-zero exit and durable <queue-dir>/<id>.md retains status: pending-operator"
  - mode: "triage-session.sh receives missing or corrupt run_health.json at session end"
    detection: "Layer 7 (cli-stdout-artifact): triage-session.sh emits triage-session: warning and WARRANTS_DEEP_ANALYSIS: false (or transcript-derived verdict) against durable .soleur/runs/<run-id>/run_health.json; CI test-scripts shard surfaces failures in Layer 6 (workflow run log)"
    alert_route: "Layer 7 (cli-stdout-artifact): stop-hook.sh exits 0 (fail-open on Stop hook so Claude Code session exit is never wedged)"

logs:
  where: "Layer 7 (cli-stdout-artifact) durable artifacts .soleur/retrospective-proposals/audit.jsonl, .soleur/retrospective-proposals/<id>.md, and .soleur/runs/<run-id>/run_health.json; Layer 6 (workflow run log) in CI test-scripts shards"
  retention: "ephemeral local gitignored .soleur/ working directory; CI workflow run log retained 90 days"

discoverability_test:
  command: bash plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh --discover
  expected_output: "ok"
```

### Observability Coverage — Layer 7 (`cli-stdout-artifact`) & Layer 6 (`workflow run log`)

Per `hr-observability-as-plan-quality-gate` and `hr-observability-layer-citation` (`plugins/soleur/agents/engineering/review/observability-coverage-reviewer.md`), this feature executes on the self-hosted CLI plugin surface (**Observability Layer 7**, `cli-stdout-artifact`), where each synchronous stdout/stderr diagnostic (`retrospective-redact:`, `triage-session:`, `proposal-queue:`, `WARRANTS_DEEP_ANALYSIS:`) is paired with a durable local artifact (`.soleur/retrospective-proposals/<id>.md`, `.soleur/retrospective-proposals/audit.jsonl`, and `.soleur/runs/<run-id>/run_health.json`), and is verified in CI via **Observability Layer 6** (`workflow run log` on `test-scripts` shards). Hosted web-platform routes do not invoke `session-retrospective-compound` (explicitly opted out on web Concierge just as `unkept-promise-hook.sh` opts out via `SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK`). All three committed scripts (`retrospective-redact.sh`, `triage-session.sh`, `proposal-queue.sh`) expose a deterministic `--discover` probe that runs in `< 1s` without network or credentials and prints `ok`.

## Guard Contract

### Guard 1 — Fail-closed proposal redaction gate (`retrospective-redact.sh`)

**Property.** No proposal byte reaches an output file, stdout stream, or proposal queue entry unless it has been scrubbed of all 20+ secret/PII classes AND verified clean (`exit 0`) by ADR-095 `plugins/soleur/skills/incident/scripts/redact-engine.py`, with symlinks, empty files, binary/NUL-byte files, and oversize inputs refused fail-closed.

**Assembly.** The single persistence chokepoint is `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh`, which executes Stage 1 (Python regex scrubber + `--mode file|issue|learning|glossary` validator) into a private scratch file, pipes that scratch file through Stage 2 (`python3 "$PLUGIN_ROOT/skills/incident/scripts/redact-engine.py" "$SCRATCH_FILE"`), and only on `rc == 0` performs Stage 3 (`os.open(..., O_NOFOLLOW)` + `os.replace` to `$OUTPUT` or stdout write). Every write path in `proposal-queue.sh` (`enqueue` body and `decide` rationale) invokes `retrospective-redact.sh` before touching `.soleur/retrospective-proposals/`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace the Stage-2 `redact-engine.py` invocation in a sandbox copy of `retrospective-redact.sh` with `true` and pass an input containing a base64-encoded Anthropic key or zero-width-split token in `--check-only` mode | RED (`retrospective-redact.test.sh` fail-closed Stage-2 verification row fails because the mutant exits 0 instead of 1) |
| 2 | Mutate `retrospective-redact.sh` to skip the Stage-1 scrubber loop (`PATTERNS = []`) so raw synthesized secrets remain in the scratch file | RED (`retrospective-redact.test.sh` scrub-and-verify row fails because Stage-2 `redact-engine.py` rejects the unscrubbed scratch file with exit 1 and writes no output file) |
| 3 | Pass an input carrying two distinct secrets on the same and subsequent lines (a compliant first Doppler token followed by a second GitHub PAT + embedded-password `postgres://` URL) while mutating substitution to `count=1` | RED (`retrospective-redact.test.sh` multi-secret row fails because the second secret survives and fails post-scrub verification) |
| 4 | Remove the symlink / binary NUL-byte guard (`-L "$INPUT"` / `b"\x00" in raw`) in a sandbox copy of `retrospective-redact.sh` | RED (`retrospective-redact.test.sh` symlink-refusal and binary-refusal rows fail) |
| 5 | **Harness row:** In `retrospective-redact.test.sh`, replace the planted dirty fixture in the fail-closed `--check-only` test with a clean fixture (`# Clean proposal`) | RED (the test expects non-zero exit on dirty input and flips to exit 0 on clean input, proving the harness is not always-RED; paired with a non-canonical must-PASS clean markdown proposal containing the word `secret` in a file path `docs/secret-handling.md` that exits 0) |

### Guard 2 — Pending-operator proposal queue and `eval-harness` classifier gate (`proposal-queue.sh`)

**Property.** Every enqueued proposal is persisted with `status: pending-operator` after passing `retrospective-redact.sh`, never auto-applies (including under `HEADLESS_MODE=true` or `--headless`), and any proposal targeting a `source_file` in `plugins/soleur/skills/eval-harness/gated-skills.json` is tagged `eval_gate_required: true` and cannot transition to `status: approved` without an `"accept": true` eval-gate verdict JSON.

**Assembly.** The chokepoint is `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` (`enqueue` and `decide` subcommands). `enqueue` reads `plugins/soleur/skills/eval-harness/gated-skills.json` to compute `eval_gate_required` across all registered classifier entries and invokes `retrospective-redact.sh` before writing `<queue-dir>/<id>.md` and `<queue-dir>/audit.jsonl`. `decide` checks `HEADLESS_MODE` / `--headless`, reads `eval_gate_required` from the stored proposal frontmatter, validates `--eval-verdict-file` JSON (`accept === true`), scrubs `--rationale`, and writes the status transition and `audit.jsonl` row.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Mutate `proposal-queue.sh` `decide` to ignore `eval_gate_required: true` (skip the `--eval-verdict-file` check) and run `decide --decision approve` on a proposal targeting `plugins/soleur/commands/go.md` without a verdict file | RED (`proposal-queue.test.sh` eval-gate refusal row fails because the mutant exits 0 and flips status to `approved`) |
| 2 | Mutate `proposal-queue.sh` `enqueue` to read an empty `gated-skills.json` array (`[]`, dispatch-vacuity mutation) and enqueue proposals for both the first entry (`plugins/soleur/commands/go.md`) and a second entry (`plugins/soleur/agents/support/ticket-triage.md`) | RED (`proposal-queue.test.sh` gated-target enumeration rows fail because `eval_gate_required` is written as `false` instead of `true`) |
| 3 | Mutate `proposal-queue.sh` `decide` to remove the `HEADLESS_MODE=true` / `--headless` refusal guard and attempt `HEADLESS_MODE=true proposal-queue.sh decide --decision approve` | RED (`proposal-queue.test.sh` headless non-auto-apply row fails because the mutant permits unattended approval) |
| 4 | Mutate `proposal-queue.sh` `enqueue` to bypass `retrospective-redact.sh` and copy `--body-file` directly into `<queue-dir>/<id>.md` | RED (`proposal-queue.test.sh` redaction-chokepoint row fails because an un-scrubbable secret body succeeds instead of aborting with zero files written) |
| 5 | **Harness row:** Pass a valid `--eval-verdict-file` containing `{"accept": false, "reason": "corpus_regressed"}` vs `{"accept": true}` to `proposal-queue.sh decide --decision approve` on a gated proposal | RED on `accept: false` and Must-PASS (`exit 0`, `status: approved`, `audit.jsonl` row appended) on `accept: true` |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "continue the #12532 issue open children issues (#12575 #12576 #12577 #12578)" [brief] | Phases 1–5; `closes: [12532, 12575, 12576, 12577, 12578]` | mapped |
| 2 | "Triage agent definition created" [issue #12575] | Phase 2 (`plugins/soleur/agents/engineering/research/session-retrospective-analyst.md`) | mapped |
| 3 | "Agent outputs a boolean \"warrants deep analysis\" decision with rationale" [issue #12575] | Phase 2 (`WARRANTS_DEEP_ANALYSIS: true\|false`, `SIGNALS_MATCHED`, `RATIONALE` in `session-retrospective-analyst.md` + `scripts/triage-session.sh`) | mapped |
| 4 | "Agent runs on standard tier (cheap)" [issue #12575] | Phase 2 (`model: haiku` pin retained with ADR-053 written justification in agent body) | mapped |
| 5 | "Threshold calibration documented" [issue #12575] | Phase 2 (5 calibrated signals documented in `session-retrospective-analyst.md`, `SKILL.md`, and enforced by `scripts/triage-session.sh`) | mapped |
| 6 | "Cloud mode compatible" [issue #12575, #12577, #12578] | Phase 2, Phase 3, Phase 4 (`Reviewed-Coverage: sequential-fallback` inline execution when `cloud-detect.sh` is non-local or subagent tool is unavailable) | mapped |
| 7 | "Redaction gate reuses existing secret-scanning infrastructure (ADR-095 pattern)" [issue #12576] | Phase 1 (`scripts/retrospective-redact.sh` delegates Stage-2 verification to `plugins/soleur/skills/incident/scripts/redact-engine.py`) | mapped |
| 8 | "Gate is fail-closed: any scrub failure aborts persistence" [issue #12576] | Phase 1 + Guard 1 (`retrospective-redact.sh` exits non-zero and writes no destination file on any scrub/engine failure) | mapped |
| 9 | "Gate covers all proposal output surfaces (files, issues, learning docs)" [issue #12576] | Phase 1 (`--mode file\|issue\|learning\|glossary` in `retrospective-redact.sh`) | mapped |
| 10 | "Unit tests for redaction patterns and fail-closed behavior" [issue #12576] | Phase 5 (`plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`) | mapped |
| 11 | "Stop hook updated to auto-fire on Claude Code" [issue #12577] | Phase 4 (`maybe_trigger_retrospective` in `plugins/soleur/hooks/stop-hook.sh`) | mapped |
| 12 | "Pipeline skills updated to invoke retrospective as final step" [issue #12577] | Phase 4 (`one-shot/SKILL.md`, `one-shot/references/run-health-schema.md`, `test-fix-loop/SKILL.md`, `ship/SKILL.md`) | mapped |
| 13 | "Manual invocation works on all harnesses" [issue #12577] | Phase 4 (`plugins/soleur/skills/session-retrospective-compound/SKILL.md`) | mapped |
| 14 | "No deferred tracking or marker files" [issue #12577] | Phase 4 (`stop-hook.sh` uses Claude Code stdin `stop_hook_active` with zero on-disk marker files) | mapped |
| 15 | "Storage location decided (markdown files, GitHub issues, or learning frontmatter)" [issue #12578] | Phase 3 (`.soleur/retrospective-proposals/<id>.md` + `audit.jsonl` managed by `scripts/proposal-queue.sh`) | mapped |
| 16 | "Approval flow matches heal-skill's diff + approve contract" [issue #12578] | Phase 3 (`proposal-queue.sh` `show` + `decide --decision approve\|reject`, never auto-applied under `--headless`) | mapped |
| 17 | "eval-harness gating for classifier skill edits" [issue #12578] | Phase 3 + Guard 2 (`proposal-queue.sh` reads `plugins/soleur/skills/eval-harness/gated-skills.json`, sets `eval_gate_required: true`, and requires `"accept": true` verdict JSON on `approve`) | mapped |
| 18 | "Audit trail for approved/rejected proposals" [issue #12578] | Phase 3 (`.soleur/retrospective-proposals/audit.jsonl` append-only scrubbed ledger + frontmatter `decided_at` / `decision_rationale`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` | asks 7–9 ("Redaction gate reuses existing secret-scanning infrastructure (ADR-095 pattern)", "Gate is fail-closed: any scrub failure aborts persistence", "Gate covers all proposal output surfaces (files, issues, learning docs)") | asked |
| `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` | asks 3, 5 ("Agent outputs a boolean \"warrants deep analysis\" decision with rationale", "Threshold calibration documented") | asked |
| `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` | asks 2–6 ("Triage agent definition created", "Agent runs on standard tier (cheap)") | asked |
| `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` | asks 15–18 ("Storage location decided", "Approval flow matches heal-skill's diff + approve contract", "eval-harness gating for classifier skill edits", "Audit trail for approved/rejected proposals") | asked |
| `plugins/soleur/skills/session-retrospective-compound/SKILL.md` | asks 1, 6, 13 ("continue the #12532 issue open children issues", "Manual invocation works on all harnesses", "Cloud mode compatible") | asked |
| `plugins/soleur/hooks/stop-hook.sh` | asks 11, 14 ("Stop hook updated to auto-fire on Claude Code", "No deferred tracking or marker files") | asked |
| `plugins/soleur/skills/one-shot/SKILL.md` & `plugins/soleur/skills/one-shot/references/run-health-schema.md` | ask 12 ("Pipeline skills updated to invoke retrospective as final step") | asked |
| `plugins/soleur/skills/test-fix-loop/SKILL.md` | ask 12 ("Pipeline skills updated to invoke retrospective as final step") | asked |
| `plugins/soleur/skills/ship/SKILL.md` | ask 12 ("Pipeline skills updated to invoke retrospective as final step") | asked |
| `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` | ask 10 ("Unit tests for redaction patterns and fail-closed behavior") | asked |
| `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` | asks 1, 15–18 ("continue the #12532 issue open children issues", proposal queue + triage + stop-hook unit tests) | asked |
| `scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv` | — | inferred — justification: ADR-240 (`scripts/test-all-corpus-weight-budget.test.sh`) requires every registered `*.test.sh` under `plugins/soleur/skills/*/test/*.test.sh` to carry a committed weight row and shard-leg assignment generated by `scripts/regenerate-shard-manifest.py --incremental --write` |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` | — | inferred — justification: `plugins/soleur/test/fixture-relative-assert.test.sh` enforces row-by-row equality against the live `fixture-scan.py --rule relative` corpus; replacing `mv "$TMP" "$OUTPUT"` in `retrospective-redact.sh` with Python atomic `os.replace` drops its row from `1` to `0`, requiring `--write-baseline` in the same commit |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur`, `scripts`
- Planned files: 15 (4 created, 11 edited) | Estimated changed lines: ~680
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] **AC1 (#12575 — Triage agent & cheap tier pin):** `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` retains `name: session-retrospective-analyst` and `model: haiku` in its frontmatter, documents the ADR-053 cheap-tier justification and the five calibrated signal thresholds (`run_health_non_clean`, `operator_correction`, `tool_failure`, `abandoned_approach`, `long_duration`), and specifies the `WARRANTS_DEEP_ANALYSIS: true|false`, `SIGNALS_MATCHED:`, and `RATIONALE:` output contract. Verification: `grep -cE 'WARRANTS_DEEP_ANALYSIS|SIGNALS_MATCHED|RATIONALE|ADR-053' plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` returns `>= 4`.
- [x] **AC2 (#12575 — Deterministic triage helper):** `bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover` exits `0` and prints `ok` on stdout; running `triage-session.sh` on a clean `run_health.json` (`status: "completed"`, `errors: []`, `goto_count: 0`, duration `< 1800s`) outputs `WARRANTS_DEEP_ANALYSIS: false`, and running it on any of the 5 degraded signal fixtures outputs `WARRANTS_DEEP_ANALYSIS: true` with the matching signal IDs in `SIGNALS_MATCHED:`.
- [x] **AC3 (#12576 — Fail-closed ADR-095 redaction gate):** `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` contains no `sed -i` call (`grep -c 'sed -i' plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` returns `0`), invokes `plugins/soleur/skills/incident/scripts/redact-engine.py` for post-scrub verification, supports both positional (`<input> [output]`) and flag (`--input`, `--output`, `--mode file|issue|learning|glossary`, `--check-only`, `--discover`) invocations, and `bash plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh --discover` exits `0` and prints `ok`.
- [x] **AC4 (#12576 — Redaction unit & mutation suite):** `bash plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` exits `0` with `fails=0`, covering all secret/PII/URL/Bearer classes, `--mode file|issue|learning|glossary`, fail-closed refusal on missing/empty/symlink/binary/oversize/encoded-secret inputs, and Guard 1 mutation rows.
- [x] **AC5 (#12577 — Claude Code Stop hook & existing ralph-loop regression):** `plugins/soleur/hooks/stop-hook.sh` defines and calls `maybe_trigger_retrospective` on true session-exit paths, honours `stop_hook_active: true` from stdin JSON with zero on-disk marker files, and `bash plugins/soleur/test/ralph-loop.test.sh` exits `0` (all 210 existing assertions pass).
- [x] **AC6 (#12577 — Pipeline final-step wiring & SKILL.md byte ceilings):** `plugins/soleur/skills/one-shot/SKILL.md`, `plugins/soleur/skills/one-shot/references/run-health-schema.md`, `plugins/soleur/skills/test-fix-loop/SKILL.md`, and `plugins/soleur/skills/ship/SKILL.md` reference `soleur:session-retrospective-compound`; `bash plugins/soleur/scripts/run-health-emit.test.sh` exits `0` (all 36 assertions pass); `wc -c < plugins/soleur/skills/one-shot/SKILL.md` is `<= 51950`; `wc -c < plugins/soleur/skills/ship/SKILL.md` is `<= 273900`; and `python3 scripts/lint-skill-body-budget.py --base origin/main` exits `0`.
- [x] **AC7 (#12578 — Proposal queue, `heal-skill` contract, `eval-harness` gating & audit trail):** `bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh --discover` exits `0` and prints `ok`, and `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` exits `0` with `fails=0` (verifying `pending-operator` initial status, `soleur:heal-skill` preview format, refusal of `--auto-apply` and `HEADLESS_MODE=true` approval, `eval_gate_required: true` detection against `plugins/soleur/skills/eval-harness/gated-skills.json`, refusal of approval without `"accept": true` verdict JSON, append-only scrubbed `audit.jsonl`, and Guard 2 mutation rows).
- [x] **AC8 (Cloud mode & harness parity):** `plugins/soleur/skills/session-retrospective-compound/SKILL.md` includes the `<!-- soleur-cloud-mode:start -->` block and `Reviewed-Coverage: sequential-fallback` disclosure, uses markdown links for all `scripts/` references, and `SOLEUR_GIT_TRIPWIRE_ALLOW=1 bun test plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts` exits `0`.
- [x] **AC9 (Repo meta-guards & shard manifest registration):** `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, and `python3 scripts/lint-trap-tempfile-ownership.py` all exit `0`.

## Domain Review

**Domains relevant:** Engineering, Product, Legal

Carried forward from `knowledge-base/project/brainstorms/2026-11-10-session-retrospective-compound-brainstorm.md` (`## Domain Assessments`) and verified against current files:

### Engineering

**Status:** reviewed (carried forward from brainstorm + ruled by `soleur:engineering:cto` on D1–D5 in `decision-challenges.md`, 2026-11-28)
**Assessment:** Sealed `run_health.json` + `phase_prompts/` prerequisite (#12573) and `soleur:engineering:review:session-forensics-analyst` (#12574) are merged on `main`. This plan completes the remaining four engineering slices (#12575–#12578) with a fail-closed two-stage ADR-095 redaction gate, deterministic + `haiku` triage, marker-free Stop hook using `stop_hook_active`, and `.soleur/retrospective-proposals/` queue gated by `soleur:heal-skill` and `soleur:eval-harness`.

### Legal

**Status:** reviewed (carried forward from brainstorm CLO assessment)
**Assessment:** Raw transcripts are an unbounded PII/secret vector; staging proposals or filing issues without fail-closed scrubbing creates a retention and breach surface. Enforcing `retrospective-redact.sh` (backed by ADR-095 `redact-engine.py`) as a mandatory fail-closed chokepoint before every write to `.soleur/retrospective-proposals/`, `audit.jsonl`, learning docs, glossary entries, or `gh issue create` bodies — while keeping `.soleur/` gitignored and ephemeral — mitigates the persistence vector.

### Product/UX Gate

**Tier:** none
**Decision:** reviewed (carried forward from brainstorm CPO assessment)
**Agents invoked:** none (depth-1 OpenCode subagent constraint; no UI surface files in `## Files to Create` or `## Files to Edit` per `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`)
**Skipped specialists:** soleur:product:spec-flow-analyzer (depth-1 subagent cannot spawn subagents; SpecFlow edge cases analyzed inline), soleur:marketing:copywriter (no customer-facing copy)
**Pencil available:** N/A (no UI surface)

#### Findings

Operator-facing internal CLI/plugin tooling (`plugins/soleur/`). Two-tier trigger (`triage-session.sh` + `model: haiku` analyst before `model: inherit` forensics) bounds per-session token cost, and `proposal-queue.sh` reuses `soleur:heal-skill` and `soleur:eval-harness` contracts rather than inventing a parallel approval UX.

## Test Plan

## Test Scenarios

### Acceptance & Unit Tests (ATDD RED → GREEN)

1. **`plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` (`unit`):**
   - **Given** a proposal containing synthesized Doppler (`dp.st....`), Anthropic (`sk-ant-...`), OpenAI (`sk-proj-...`), Soleur BYOK (`sk-soleur-...`), GitHub (`ghp_...`, `github_pat_...`), Stripe (`sk_live_...`, `whsec_...`), Supabase (`sbp_...`, `eyJ...`), Slack (`xoxb-...`), AWS (`AKIA...`), `postgres://user:pass@host/db`, `Authorization: Bearer ...`, `ANTHROPIC_API_KEY=...`, email (`jane.roe@example.invalid`), IPv4, UUID, Linear upload URL, and Cloudflare 40-char token, **when** `retrospective-redact.sh <in> <out>` runs, **then** it exits `0`, writes `<out>` with every sensitive value replaced by `[REDACTED]` (and `[linear-image: REDACTED]`), and `redact-engine.py <out>` exits `0`.
   - **Given** a missing file, empty file, symlink input, symlink output, binary file containing NUL (`\x00`), or file exceeding `REDACT_MAX_INPUT_BYTES`, **when** `retrospective-redact.sh` runs, **then** it exits non-zero (`1` or `2`), writes no destination file, and leaks no secret bytes on stdout/stderr.
   - **Given** a file containing a base64-encoded secret or zero-width-split secret in `--check-only` mode (or when Stage 1 is bypassed in Guard 1 Mutation 1/2), **when** `retrospective-redact.sh` runs, **then** Stage-2 `redact-engine.py` catches it, exits `1`, and leaves no output file.
   - **Given** `--mode issue`, **when** the input contains `@octocat` outside code spans and `` `@keep_in_code` `` inside backticks, **then** `@octocat` is scrubbed to `@[redacted-user]` while `` `@keep_in_code` `` is preserved.
   - **Given** `--mode learning` without YAML frontmatter `---`, **when** `retrospective-redact.sh` runs, **then** it fails closed with exit `1`.

2. **`plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (`unit` & `integration`):**
   - **Given** a clean `run_health.json` (`status: "completed"`, `errors: []`, `goto_count: 0`, duration `120s`) and clean transcript, **when** `triage-session.sh` runs, **then** it prints `WARRANTS_DEEP_ANALYSIS: false` and `SIGNALS_MATCHED: none`.
   - **Given** each of the 5 degraded fixtures (`run_health.json` with `status: "failed"` or `goto_count: 2`; transcript with operator correction; transcript with 2 tool failures; `phase_prompts/3.attempt-2.md`; `run_health.json` with 45-minute duration), **when** `triage-session.sh` runs, **then** it prints `WARRANTS_DEEP_ANALYSIS: true` and lists the exact signal ID in `SIGNALS_MATCHED:`.
   - **Given** a proposal body targeting `plugins/soleur/commands/go.md` (present in `gated-skills.json`), **when** `proposal-queue.sh enqueue` runs, **then** `<queue-dir>/<id>.md` is created with `status: pending-operator`, `eval_gate_required: true`, `eval_target: go-routing`, scrubbed body, and an `"event": "enqueued"` row in `audit.jsonl`.
   - **Given** a gated proposal (`eval_gate_required: true`), **when** `proposal-queue.sh decide --id <id> --decision approve` runs without `--eval-verdict-file` or with `{"accept": false}`, **then** it exits `1` and status remains `pending-operator`.
   - **Given** the same gated proposal and a verdict file containing `{"accept": true}`, **when** `proposal-queue.sh decide --id <id> --decision approve --rationale "Verified non-regression" --eval-verdict-file <verdict.json>` runs, **then** it exits `0`, updates frontmatter to `status: approved`, and appends an `"event": "decided"` row to `audit.jsonl`.
   - **Given** `HEADLESS_MODE=true` or `--auto-apply`, **when** `proposal-queue.sh` is invoked to auto-apply or approve a proposal, **then** it exits `1` fail-closed.
   - **Given** `plugins/soleur/hooks/stop-hook.sh` invoked on stdin JSON `{"transcript_path": "<degraded-transcript>", "stop_hook_active": false}` with `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`, **when** no active ralph-loop exists, **then** `stop-hook.sh` emits `session-retrospective: WARRANTS_DEEP_ANALYSIS=true` on stderr and a JSON `"decision": "block"` prompting `soleur:session-retrospective-compound`; when re-invoked with `"stop_hook_active": true`, it exits `0` with empty stdout and zero marker files created.

## Dependencies & Risks

- **Risk 1 — Lifecycle `SKILL.md` byte ceilings (`lint-skill-body-budget.py`):** `ship/SKILL.md` has only 69 bytes of headroom on `origin/main`. Mitigation: apply the 341-byte trim at `ship/SKILL.md:2983` in the same edit as Step 3.95 and assert `wc -c <= 273900` and `python3 scripts/lint-skill-body-budget.py --base origin/main` exiting `0`.
- **Risk 2 — `ralph-loop.test.sh` mutation matrix (`rb3_mut`) sensitivity:** `ralph-loop.test.sh:1320-1360` mutates exact lines at the tail of `plugins/soleur/hooks/stop-hook.sh`. Mitigation: place `maybe_trigger_retrospective` near the top of `stop-hook.sh`, invoke it only on exit-0 branches, leave lines 450-467 byte-identical, and run `bash plugins/soleur/test/ralph-loop.test.sh` in full.
- **Risk 3 — `fixture-relative-assert.test.sh` baseline equality pin:** Removing `mv "$TMP" "$OUTPUT"` from `retrospective-redact.sh` lowers its site count in `fixture-relative-assert.baseline.txt` from `1` to `0`, and every new `.sh` file is scanned. Mitigation: verify `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` reports `SITES=0` on all new/edited scripts and regenerate `plugins/soleur/test/fixture-relative-assert.baseline.txt` via `--write-baseline` in the same commit.

## References & Research

- Parent Epic: `#12532` (`feat(engineering): session-end retrospective skill — fresh-context transcript analysis for workflow/agent/skill improvements`)
- Open Children Issues: `#12575`, `#12576`, `#12577`, `#12578`
- Closed Prerequisite Issues & PRs: `#12573` (PR `#12996`), `#12574` (PR `#12649`), scaffold PR `#12565`
- Brainstorm: `knowledge-base/project/brainstorms/2026-11-10-session-retrospective-compound-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-one-shot-12532-retrospective-children/spec.md`
- Decision Challenges: `knowledge-base/project/specs/feat-one-shot-12532-retrospective-children/decision-challenges.md`
- Related ADRs: ADR-053 (per-call model tiering), ADR-095 (redaction engine hardening), ADR-110 (harness semantic model tier map), ADR-179 (Read-surface plugin-root anchoring), ADR-226 (canonical component references), ADR-240 (checked-in shard assignment)
