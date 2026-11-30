---
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Spec: session-retrospective-compound — Open Sub-Issues (#12575, #12576, #12577, #12578) of #12532

## Problem Statement

Parent epic #12532 (`feat(engineering): session-end retrospective skill — fresh-context transcript analysis for workflow/agent/skill improvements`) established the two-stage architecture for mining session transcripts via a fresh-context analyst without self-report bias. Two prerequisites are already merged and closed:

- **#12573 (closed by PR #12996):** Instrumented `soleur:one-shot` and `soleur:test-fix-loop` via `plugins/soleur/scripts/run-health-emit.sh` to emit sealed `.soleur/runs/<run-id>/run_health.json` and `phase_prompts/` snapshots.
- **#12574 (closed by PR #12649):** Created the judgment-tier fresh-context forensic analysis agent `soleur:engineering:review:session-forensics-analyst` (`plugins/soleur/agents/engineering/review/session-forensics-analyst.md`, `model: inherit`).

Four open child issues remain before #12532 is production-complete and all five issues can close:

1. **#12575 — Triage agent (`model: haiku`) and calibrated warrant decision:** `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` is an incomplete 36-line stub without calibrated signal thresholds, deterministic signal extraction, or a machine-parseable `WARRANTS_DEEP_ANALYSIS: true|false` output contract.
2. **#12576 — Fail-closed redaction gate for proposal output:** `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` is a 51-line stub that checks only 6 regexes with non-portable `sed -i -E`, does not reuse the ADR-095 hardened redaction engine (`plugins/soleur/skills/incident/scripts/redact-engine.py`), does not refuse symlinks/binary/oversize inputs, and lacks surface-mode validation (`--mode file|issue|learning|glossary`).
3. **#12577 — Cross-harness session-end trigger (Stop hook + pipeline final-step + manual):** `plugins/soleur/hooks/stop-hook.sh` does not fire or emit the retrospective trigger on Claude Code session exit, and the pipeline skills (`soleur:one-shot`, `soleur:test-fix-loop`, `soleur:ship`) do not invoke `soleur:session-retrospective-compound` at run completion or degraded exit.
4. **#12578 — Proposal queue storage + `soleur:heal-skill` / `soleur:eval-harness` integration:** No durable proposal queue script or audit trail exists to store `pending-operator` proposals under `.soleur/retrospective-proposals/`, enforce `soleur:heal-skill`'s diff-and-approve-before-apply contract (never auto-applying under `--headless`), or enforce `soleur:eval-harness` validation when a proposal targets a classifier file in `plugins/soleur/skills/eval-harness/gated-skills.json`.

## Goals

- **G1 (#12575):** Complete `soleur:engineering:research:session-retrospective-analyst` (`model: haiku` cheap tier) and pair it with a deterministic helper `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` that evaluates five calibrated signals and outputs `WARRANTS_DEEP_ANALYSIS: true|false`, `SIGNALS_MATCHED: <list>`, and `RATIONALE: <summary>`.
- **G2 (#12576):** Replace the `retrospective-redact.sh` stub with a POSIX-portable, fail-closed two-stage redaction gate (deterministic Python scrub + ADR-095 `redact-engine.py` post-scrub verification) covering all proposal output surfaces (`file`, `issue`, `learning`, `glossary`).
- **G3 (#12577):** Wire the cross-harness session-end trigger across Claude Code (`plugins/soleur/hooks/stop-hook.sh` using `stop_hook_active` with zero on-disk marker files), pipeline final steps (`soleur:one-shot`, `soleur:test-fix-loop`, `soleur:ship`), and manual invocation (`soleur:session-retrospective-compound`) with cloud-mode sequential fallback disclosure (`Reviewed-Coverage: sequential-fallback`).
- **G4 (#12578):** Implement `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` storing scrubbed proposals and an append-only `audit.jsonl` under gitignored `.soleur/retrospective-proposals/`, enforcing `soleur:heal-skill` diff preview + operator approval and `soleur:eval-harness` gating via `plugins/soleur/skills/eval-harness/gated-skills.json`.

## Non-Goals

- Cross-session clustering or deduplication of proposals across multiple runs.
- Auto-application of any proposal to skills, agents, workflows, or rules (even when `--headless` or `HEADLESS_MODE=true` is set).
- In-session scaffolding of new skills or agents (new-component proposals are filed as `forensics-proposal`-labeled GitHub issues after operator approval).
- Real-time Stop-hook execution on harnesses without a blocking Stop hook (OpenCode, Devin Cloud, Grok Build use pipeline final-step + manual invocation).
- Redacting the raw input transcript before the fresh-context analyst reads it (raw in, scrubbed out).

## Functional Requirements

- **FR1 (Triage Output Contract — #12575):** `soleur:engineering:research:session-retrospective-analyst` and `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` MUST output three machine-parseable lines:
  - `WARRANTS_DEEP_ANALYSIS: true` or `WARRANTS_DEEP_ANALYSIS: false`
  - `SIGNALS_MATCHED: <comma-separated signal ids or none>`
  - `RATIONALE: <single-line explanation citing matched signals and counts>`
- **FR2 (Calibrated Triage Signals — #12575):** Triage MUST evaluate five calibrated signal classes:
  1. `run_health_non_clean`: `run_health.json` has `status` in `{"failed", "budget-capped"}`, `errors` length `>= 1`, `goto_count >= 1`, `reviewed_coverage == "degraded"`, or `seats_summary.escalated >= 1`.
  2. `operator_correction`: transcript contains `>= 1` operator redirection/correction marker.
  3. `tool_failure`: transcript contains `>= 2` non-zero tool/command exit or hook/permission denial markers (`permission.rejected`, `PreToolUse` deny, non-zero exit code).
  4. `abandoned_approach`: `phase_prompts/` contains any `*.attempt-2.md` retry snapshot, or transcript/session-state records `verb: goto` or `git reset --hard`.
  5. `long_duration`: run or session duration exceeds `--duration-threshold-sec` (default `1800` seconds / 30 minutes) computed from `started_at` to `completed_at`.
- **FR3 (Cheap Tier Pin & Justification — #12575):** `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` MUST keep its existing frontmatter (`name: session-retrospective-analyst`, `description: ...`, `model: haiku`) so `agents.manifest.json` and generated harness stubs stay invariant, and its body MUST state the ADR-053 written justification for the `model: haiku` floor pin and hand off deep analysis to `soleur:engineering:review:session-forensics-analyst`.
- **FR4 (Two-Stage Fail-Closed Redaction Gate — #12576):** `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` MUST:
  1. Validate input (refuse missing, empty, unreadable, symlink, binary/NUL-byte, or `> REDACT_MAX_INPUT_BYTES` files with non-zero exit).
  2. Scrub secret, token, URL-credential, bearer, env-var, and PII patterns in Python (without non-portable `sed -i`).
  3. Verify the scrubbed output by running `plugins/soleur/skills/incident/scripts/redact-engine.py` (ADR-095 whole-string NFKC, zero-width/control/bidi strip, confusable fold, whitespace-reflow, base64/hex/percent decode, and headerless-PEM DER key detection).
  4. Fail closed (non-zero exit, zero bytes written to destination, no secret value echoed to stdout/stderr) if `redact-engine.py` reports any residual or encoded finding (`rc=1`), cannot evaluate (`rc=2`), or if any surface-mode check fails.
- **FR5 (Proposal Output Surface Modes — #12576):** `retrospective-redact.sh` MUST support both positional usage (`retrospective-redact.sh <input-file> [output-file]`) and flag usage (`--input <path> [--output <path>] [--mode file|issue|learning|glossary] [--check-only] [--discover]`), enforcing surface-specific invariants:
  - `file`: general proposal queue markdown/JSON.
  - `issue`: GitHub issue body — scrubs external `@username` mentions outside code spans so `gh issue create` cannot trigger unintended notifications.
  - `learning`: learning markdown — verifies leading YAML frontmatter (`---`) survives intact.
  - `glossary`: glossary entry — verifies pointer structure survives intact.
- **FR6 (Claude Code Stop-Hook Session-End Trigger — #12577):** `plugins/soleur/hooks/stop-hook.sh` MUST invoke a marker-free session-end retrospective check on true session-exit paths (when no active ralph-loop blocks the stop, or when a ralph-loop terminates/completes and removes its state file):
  - Honours `stop_hook_active: true` from stdin JSON so it never blocks more than once per stop-chain and creates zero on-disk marker files.
  - Runs only when `SOLEUR_DISABLE_RETROSPECTIVE_STOP_HOOK` is not `1` and stdin JSON provides a readable `.transcript_path` (or `SOLEUR_RETROSPECTIVE_RUN_DIR` / `$PROJECT_ROOT/.soleur/runs/` holds a sealed `run_health.json` with `SOLEUR_RETROSPECTIVE_ON_STOP=1`).
  - Invokes `triage-session.sh`; when `WARRANTS_DEEP_ANALYSIS: true`, emits `session-retrospective: WARRANTS_DEEP_ANALYSIS=true signals=<...>` on stderr and, when `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1` (or when `transcript_path` is supplied and `stop_hook_active` is false), emits a one-shot Stop hook `{"decision":"block","reason":...,"systemMessage":...}` instructing the agent to run `soleur:session-retrospective-compound`.
- **FR7 (Pipeline Final-Step & Manual Triggers — #12577):** `plugins/soleur/skills/one-shot/SKILL.md` (with detail in `plugins/soleur/skills/one-shot/references/run-health-schema.md`), `plugins/soleur/skills/test-fix-loop/SKILL.md`, and `plugins/soleur/skills/ship/SKILL.md` MUST invoke `soleur:session-retrospective-compound` after sealing `run_health.json` (or at final pre-cleanup completion in `soleur:ship`), and `plugins/soleur/skills/session-retrospective-compound/SKILL.md` MUST support direct manual invocation across Claude Code, OpenCode, Devin Cloud, and Grok Build.
- **FR8 (Cloud & Depth-1 Sequential Fallback — #12575, #12577, #12578):** When running in Devin Cloud (`cloud-detect.sh` returns `not-local:<reason>` other than `no-devin-env`) or in a depth-1 child session where subagent spawning is unavailable, `soleur:session-retrospective-compound` MUST execute triage (`triage-session.sh` + inline `session-retrospective-analyst` rubric) and deep analysis (inline `session-forensics-analyst` rubric) sequentially inline and record `Reviewed-Coverage: sequential-fallback` in the proposal frontmatter and report output.
- **FR9 (Proposal Queue Storage & Scrubbed Persistence — #12578):** `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` MUST store proposals under `.soleur/retrospective-proposals/` (overridable via `--queue-dir <dir>` or `RETROSPECTIVE_QUEUE_DIR`), passing every proposal body and rationale through `retrospective-redact.sh` BEFORE writing `<queue-dir>/<id>.md` or appending to `<queue-dir>/audit.jsonl`.
- **FR10 (`soleur:heal-skill` Approval Contract & Headless Guard — #12578):** `proposal-queue.sh` MUST initialize every enqueued proposal with `status: pending-operator`, render a `soleur:heal-skill`-compatible diff/review preview (`show --id <id>`), transition status only via explicit `decide --id <id> --decision <approve|reject> --rationale <text>`, and refuse any `--auto-apply` flag or unattended `HEADLESS_MODE=true` / `--headless` approval attempt fail-closed.
- **FR11 (`soleur:eval-harness` Classifier Gating — #12578):** On `enqueue`, `proposal-queue.sh` MUST check `--target-file` against `plugins/soleur/skills/eval-harness/gated-skills.json`. If the target file matches a gated classifier source (`plugins/soleur/commands/go.md`, `plugins/soleur/agents/support/ticket-triage.md`, `plugins/soleur/skills/brainstorm/references/brainstorm-domain-config.md`, `plugins/soleur/skills/incident/SKILL.md`), it MUST set `eval_gate_required: true` and `eval_target: <target>`. On `decide --decision approve`, if `eval_gate_required: true`, `proposal-queue.sh` MUST refuse approval fail-closed unless `--eval-verdict-file <json>` is supplied and parses as JSON with `"accept": true`.
- **FR12 (Append-Only Audit Trail — #12578):** Every `enqueue` and `decide` transition MUST append a JSON line to `<queue-dir>/audit.jsonl` recording `{timestamp, event, id, category, target_file, from_status, to_status, eval_gate_required, eval_accepted, rationale}` with all fields scrubbed through `retrospective-redact.sh`.

## Technical Requirements

- **TR1 (SKILL.md Byte-Ceiling Compliance):** `plugins/soleur/skills/one-shot/SKILL.md` MUST stay `<= 51,950` bytes (ceiling `52,000` in `plugins/soleur/test/skill-body-budget.json`) and `plugins/soleur/skills/ship/SKILL.md` MUST stay `<= 273,900` bytes (ceiling `273,955` in `plugins/soleur/test/skill-body-budget.json`), verified by `python3 scripts/lint-skill-body-budget.py --base origin/main`.
- **TR2 (Zero `SOLEUR_*` Unregistered Sentinel Leaks):** Scripts under `plugins/soleur/skills/session-retrospective-compound/scripts/*.sh` MUST prefix diagnostics with `retrospective-redact:`, `triage-session:`, or `proposal-queue:` (never unregistered `echo "SOLEUR_..."` / `printf 'SOLEUR_...'` sentinels that would trip `apps/web-platform/test/git-lock-marker-telemetry.test.ts`).
- **TR3 (Test Suite Placement & Shard Manifest Registration):** Registered bash test suites MUST live at `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` and `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (matching `SUITE_GLOBS` `'plugins/soleur/skills/*/test/*.test.sh'` in `scripts/test-all.sh`), and `python3 scripts/regenerate-shard-manifest.py --incremental --write` MUST be run so `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` carry committed rows.
- **TR4 (Fixture & Trap Hygiene):** All new shell scripts and test suites MUST satisfy `python3 plugins/soleur/test/lib/fixture-scan.py` (`SITES=0` on `relative`, `operand`, and `cd`), `python3 scripts/lint-trap-tempfile-ownership.py` (every `mktemp` owned by an `EXIT` trap in the same scope), and `plugins/soleur/test/fixture-relative-assert.test.sh` (regenerating `plugins/soleur/test/fixture-relative-assert.baseline.txt` via `--write-baseline` in the same commit when `retrospective-redact.sh`'s baseline site count drops from `1` to `0`).
- **TR5 (Synthesized Fixtures Only):** All test secrets and PII fixtures MUST be synthesized or runtime-assembled (`cq-test-fixtures-synthesized-only`, `cq-regex-unicode-separators-escape-only`) so `.gitleaks.toml` and GitHub push protection never fire on committed files.
- **TR6 (Clean-Room Implementation):** AGPL-3.0 clean-room spec-driven implementation — zero code lifted from HephaestusNG.

## User-Brand Impact

- **If this lands broken, the user experiences:** (1) An unredacted or partially redacted retrospective proposal written to `.soleur/retrospective-proposals/`, `knowledge-base/project/learnings/`, or a `forensics-proposal` GitHub issue body containing raw credentials or PII from the session transcript; (2) an unattended `--headless` run silently mutating a skill or classifier (`go.md`, `ticket-triage.md`) without operator approval or `eval-harness` validation; or (3) a broken `stop-hook.sh` wedging Claude Code session exit or breaking active ralph-loops.
- **If this leaks, the user's data / workflow is exposed via:** proposal markdown files, `audit.jsonl`, learning documents committed to git, or `gh issue create` bodies published to GitHub carrying raw transcript secrets (Doppler tokens, Anthropic/OpenAI/Stripe keys, Supabase JWTs, database DSNs, Bearer headers, customer emails).
- **Brand-survival threshold:** `single-user incident`
