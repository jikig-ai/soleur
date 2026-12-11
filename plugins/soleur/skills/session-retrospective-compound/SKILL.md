---
name: session-retrospective-compound
description: This skill should be used when running session-end retrospectives that analyze transcripts and produce improvement proposals.
---

<!-- soleur-cloud-mode:start -->
**Cloud Mode (Devin):** before pipeline work run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cloud-detect.sh"`. If `CLAUDE_PLUGIN_ROOT` is unset (cloud exec shells do not export it), resolve the root by IDENTITY, never by script basename: for `d` in `"$HOME/.local/share/devin/cli/plugins/cache"` and `/opt/.devin/plugins`, skip unless `[ -d "$d" ]`, then `MANIFEST="$(find "$d" -path '*/.claude-plugin/plugin.json' -exec grep -l '"name"[[:space:]]*:[[:space:]]*"soleur"' {} + 2>/dev/null | head -1)"`, `ROOT="${MANIFEST%/.claude-plugin/plugin.json}"` — one resolution, two consumers: `$ROOT/scripts/cloud-detect.sh` and `$ROOT/scripts/precommit-guard.sh`. (Shape check, not authentication: a planted `{"name":"soleur"}` dir passes — ADR-179 A11.) `local` or `not-local:no-devin-env` proceeds normally; any other `not-local:<reason>` applies `<plugin-root>/devin/INSTRUCTIONS.md` §Cloud Mode: emit the `--banner`, fan out sequentially with `Reviewed-Coverage: sequential-fallback` disclosure (never claim an independent review ran), `message_user` ack before any secrets read or production mutation, and run `precommit-guard.sh` before any `git commit` — hooks do not fire in cloud.
<!-- soleur-cloud-mode:end -->

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# Skill: session-retrospective-compound

Session-end retrospective that mines a session transcript and `run_health.json` ledger (sealed or not) via a **fresh-context agent** and emits improvement proposals as `pending-operator` review items. Never auto-applies, including under `--headless`.

## Trigger (tiered, cross-harness — `#12577`)

- **Claude Code:** Stop hook (`plugins/soleur/hooks/stop-hook.sh`) auto-runs `maybe_trigger_retrospective` at true session end using stdin `stop_hook_active` (zero on-disk marker files).
- **All harnesses:** Pipeline skills (`soleur:one-shot`, `soleur:test-fix-loop`, `soleur:ship`) invoke this skill as their final step (one-shot and test-fix-loop after sealing `run_health.json`; ship before cleanup, with `--live-run`).
- **All harnesses:** Manual invocation (`soleur:session-retrospective-compound`) anytime.

## Input & Cost Control (`#12575`, `#12576`)

- **Two-tier trigger:** [scripts/triage-session.sh](./scripts/triage-session.sh) and the cheap-tier triage agent (`soleur:engineering:research:session-retrospective-analyst`, `model: haiku`) evaluate seven calibrated signals (`run_health_non_clean`, `run_health_unsealed`, `operator_correction >= 1`, `tool_failure >= 3`, `compaction >= 2`, `abandoned_approach >= 1`, `long_duration > 1800s`; on a Claude transcript `tool_failure` and `compaction` count the whole file, the other transcript signals read its tail; an unrecognized transcript is matched on the tail only and never raises `compaction`) and emit `WARRANTS_DEEP_ANALYSIS: true|false`. Judgment-tier deep forensic analysis (`soleur:engineering:review:session-forensics-analyst`, `model: inherit`) runs only when triage outputs `WARRANTS_DEEP_ANALYSIS: true`.
- **Input:** Raw transcript plus optional `.soleur/runs/<run-id>/run_health.json` and `phase_prompts/` for maximum signal fidelity.
- **Output:** Scrubbed by the fail-closed ADR-095 redaction gate [scripts/retrospective-redact.sh](./scripts/retrospective-redact.sh) before persistence to [scripts/proposal-queue.sh](./scripts/proposal-queue.sh) (raw in, scrubbed out).

## Execution Flow

### Phase 0: Setup & Cloud-Mode Check

1. Load `CLAUDE.md` if present and verify a usable git repository.
2. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cloud-detect.sh"`. In a `not-local` session (or on a depth-1 subagent surface where nested agent spawns are unavailable), run Phases 1–2 sequentially inline and record `Reviewed-Coverage: sequential-fallback` (`--reviewed-coverage sequential-fallback` on queue entries).

### Phase 1: Calibrated Cheap-Tier Triage (`#12575`)

1. Pick the ledger, first match wins: the caller's `--run-dir`; the last `run_health_dir:` line in `knowledge-base/project/specs/<branch>/session-state.md` if it is a non-symlink directory under `.soleur/runs/`; the newest `.soleur/runs/<branch>-<YYYYMMDDTHHMMSSZ>/run_health.json` whose suffix after `<branch>-` is exactly that stamp (`feat-x` never picks `feat-x-2-<stamp>`); else no `--run-dir`. Never another branch's ledger. Keep an unsealed ledger (triage reports `run_health_unsealed`); forward `--live-run` to triage only when your caller passed it (ship 3.95: a parent one-shot may still own the ledger); a hand-run retro never passes it. A test-fix-loop ledger (`<branch>-tfl-<utc>`) arrives only through `--run-dir`. Also find the session transcript path.
2. Run deterministic pre-evaluation via [scripts/triage-session.sh](./scripts/triage-session.sh):

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/triage-session.sh" \
     --run-dir "$RUN_DIR" \
     --transcript "$TRANSCRIPT_PATH" ${LIVE_RUN:+--live-run}
   ```

3. When subagent spawning is available and further transcript header disambiguation is needed, spawn `soleur:engineering:research:session-retrospective-analyst` with ONLY the transcript path, `run_health.json` path, pre-computed `triage-session.sh` output, and framing note (zero conversation history).
4. If the triage verdict is `WARRANTS_DEEP_ANALYSIS: false`, report the rationale and stop cleanly, unless the RATIONALE starts `Inconclusive:` (it carries `count=tail-only` or `read=failed`) or stderr printed a `triage-session: warning:` read line: then report the result as inconclusive, quoting that line, and do not call the session clean.

### Phase 2: Fresh-Context Deep Forensic Analysis (`#12574`)

When `WARRANTS_DEEP_ANALYSIS: true`, spawn `soleur:engineering:review:session-forensics-analyst` (`model: inherit`) with ONLY the raw transcript path, optional `run_health.json` + `phase_prompts/` directory, and a framing note that quotes the triage `SIGNALS_MATCHED` and `RATIONALE` lines. A `RATIONALE` carrying `count=tail-only` means the whole-file read failed and `tool_failure`/`compaction` came from the tail only: say so in the framing note, and quote any `triage-session: warning:` stderr line there too. When `run_health_unsealed` is among them, the note says the ledger is partial: derive phase outcomes from the transcript, and propose the missing `--seal` as a finding. The analyst correlates prompts to failures and produces proposals across:

1. **Workflow/agent/skill/rule/operator-guidance improvement proposals** — formatted to the `soleur:heal-skill` Step 4 diff preview contract (`**Target:**`, `**Issue discovered:**`, `**Root cause:**`, `**Current (incorrect):**`, `**Corrected:**`, `**Verification:**`).
2. **New-component proposals** — tagged `file-as: forensics-proposal` (filed as GitHub issues with label `forensics-proposal` only after operator approval).
3. **Learning captures** — `soleur:compound`-compatible YAML-frontmatter learning drafts.
4. **Glossary entries** — `soleur:kb-glossary`-compatible term definitions.
5. **Test additions** — target test suite path and assertion specification.

### Phase 3: Fail-Closed Redaction Gate & Proposal Queue Persistence (`#12576`, `#12578`)

1. For each proposal emitted in Phase 2, write the candidate body to a private scratch file and enqueue it via [scripts/proposal-queue.sh](./scripts/proposal-queue.sh), which runs [scripts/retrospective-redact.sh](./scripts/retrospective-redact.sh) (Stage-1 Python scrub + Stage-2 ADR-095 `redact-engine.py` verification) before writing to `.soleur/retrospective-proposals/<id>.md` and `.soleur/retrospective-proposals/audit.jsonl`:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/proposal-queue.sh" enqueue \
     --id "$PROPOSAL_ID" \
     --category "$CATEGORY" \
     --title "$TITLE" \
     --target-file "$TARGET_FILE" \
     --run-id "$RUN_ID" \
     --reviewed-coverage "$COVERAGE" \
     --body-file "$CANDIDATE_BODY_FILE"
   ```

2. If [scripts/retrospective-redact.sh](./scripts/retrospective-redact.sh) exits non-zero, persistence aborts fail-closed with zero destination bytes written. Never retry by weakening redaction.

### Phase 4: Operator Review, `soleur:heal-skill` Approval & `soleur:eval-harness` Gating (`#12578`)

1. List and preview queued `pending-operator` proposals:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/proposal-queue.sh" list --status pending-operator
   bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/proposal-queue.sh" show --id "$PROPOSAL_ID"
   ```

2. **Never auto-apply, including under `--headless` or `HEADLESS_MODE=true`.** In headless or pipeline runs, leave all proposals in `status: pending-operator` and report the queued IDs.
3. In an interactive session, when the operator reviews a proposal diff and explicitly approves or rejects it:
   - **Classifier eval-harness gate:** If the proposal has `eval_gate_required: true` (its `target_file` matches an entry in `plugins/soleur/skills/eval-harness/gated-skills.json`), run `soleur:eval-harness` (`node "${CLAUDE_PLUGIN_ROOT}/skills/eval-harness/scripts/eval-gate.cjs"`) first and pass `--eval-verdict-file <verdict.json>` to `proposal-queue.sh decide`. Approval is refused fail-closed unless the verdict JSON carries `"accept": true`.
   - Record the decision and audit trail via [scripts/proposal-queue.sh](./scripts/proposal-queue.sh):

     ```bash
     bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/proposal-queue.sh" decide \
       --id "$PROPOSAL_ID" \
       --decision approve \
       --rationale "$OPERATOR_RATIONALE" \
       --eval-verdict-file "$VERDICT_JSON"
     ```

   - Only after `proposal-queue.sh decide --decision approve` exits `0`:
     - For `workflow`/`agent`/`skill` edits: apply the approved diff following `soleur:heal-skill` Steps 5–6.
     - Once the PR that implemented it reads merged (`gh pr view <N> --json state --jq .state` prints `MERGED`), record it: `bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/proposal-queue.sh" apply --id "$PROPOSAL_ID" --pr <N> --rationale "<one line>"`. If the PR is not merged yet, leave the proposal `approved` and say so in the report.
     - For `new-component` proposals: ensure the `forensics-proposal` label exists and file the scrubbed issue with a milestone:

       ```bash
       gh label create forensics-proposal --color 1D76DB --description "New-component proposal surfaced by session-retrospective-compound forensics" 2>/dev/null || true
       gh issue create --label forensics-proposal --label type/feature --milestone "Post-MVP / Later" --title "$TITLE" --body-file "$SCRUBBED_ISSUE_BODY"
       ```

     - For `learning` / `glossary` captures: write the scrubbed artifact via `soleur:compound` or `soleur:kb-glossary`.

## Non-Goals

- Auto-application of any proposal (always `pending-operator` first)
- In-session scaffolding of new agents or skills (filed as `forensics-proposal` issues after approval)
- On-disk Stop-hook session marker files or deferred cross-session tracking
