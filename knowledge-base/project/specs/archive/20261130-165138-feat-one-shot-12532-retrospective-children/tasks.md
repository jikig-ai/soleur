# Tasks: session-retrospective-compound — Open Sub-Issues (#12575, #12576, #12577, #12578) of #12532

**Plan:** `knowledge-base/project/plans/2026-11-28-feat-session-retrospective-compound-children-plan.md`
**Spec:** `knowledge-base/project/specs/feat-one-shot-12532-retrospective-children/spec.md`
**Branch:** `feat-one-shot-12532-retrospective-children`
**Closes:** `#12532`, `#12575`, `#12576`, `#12577`, `#12578`

## Phase 1: Fail-Closed Redaction Gate (#12576)

- [x] **1.1** Rewrite `plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh` as a POSIX-portable bash + Python two-stage fail-closed redaction gate:
  - Support legacy positional `<input-file> [output-file]` and flags `--input <path>`, `--output <path>`, `--mode <file|issue|learning|glossary>`, `--check-only`, and `--discover`.
  - Refuse missing, empty, unreadable, symlink (`-L`), binary/NUL-byte (`\x00`), or oversize (`> REDACT_MAX_INPUT_BYTES`, default 1 MiB) inputs fail-closed with non-zero exit (`1` or `2`).
  - Scrub all 20+ secret/PII/URL/Bearer classes in Python without `sed -i`, apply surface-mode rules (`issue` `@username` scrubbing outside code spans, `learning` frontmatter check, `glossary` pointer check), and verify the scrubbed scratch file via `python3 "$PLUGIN_ROOT/skills/incident/scripts/redact-engine.py"` (ADR-095).
  - Write output atomically in Python using `os.open(..., O_NOFOLLOW)` + `os.replace` so `fixture-scan.py --rule relative` reports `SITES=0`.
  - Implement `--discover` self-test printing `ok` on stdout and exiting `0`. (AC3)

## Phase 2: Triage Agent (`model: haiku`) & Calibrated Warrant Helper (#12575)

- [x] **2.1** Create `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` (`chmod +x`) to deterministically evaluate `run_health.json`, `phase_prompts/`, `session-state.md`, and transcript files across the five calibrated signals (`run_health_non_clean`, `operator_correction >= 1`, `tool_failure >= 2`, `abandoned_approach >= 1`, `long_duration > 1800s` default) and output `WARRANTS_DEEP_ANALYSIS: true|false`, `SIGNALS_MATCHED: <list|none>`, and `RATIONALE: <summary>`, plus `--discover` printing `ok`. (AC2)
- [x] **2.2** Complete `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` body while keeping its YAML frontmatter (`name: session-retrospective-analyst`, `description: ...`, `model: haiku`) byte-identical: document the ADR-053 `model: haiku` justification, the 5 calibrated signal thresholds, the `WARRANTS_DEEP_ANALYSIS` / `SIGNALS_MATCHED` / `RATIONALE` output contract, handoff to `soleur:engineering:review:session-forensics-analyst`, and `Reviewed-Coverage: sequential-fallback` cloud-mode behavior. (AC1, AC8)

## Phase 3: Proposal Queue Storage + `soleur:heal-skill` & `soleur:eval-harness` Integration (#12578)

- [x] **3.1** Create `plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh` (`chmod +x`) managing `.soleur/retrospective-proposals/<id>.md` and `.soleur/retrospective-proposals/audit.jsonl`:
  - `enqueue`: validate `--id` token (`^[A-Za-z0-9._-]+$`), refuse `--auto-apply`, scrub `--body-file` through `retrospective-redact.sh` (with `--mode` derived from `--category`), check `--target-file` against `plugins/soleur/skills/eval-harness/gated-skills.json` to set `eval_gate_required: true|false` and `eval_target`, write `<queue-dir>/<id>.md` with `status: pending-operator` and `soleur:heal-skill` diff preview structure, and append an `"event": "enqueued"` row to `audit.jsonl`.
  - `list` and `show`: list proposals by status (`--json` supported) and display `soleur:heal-skill`-compatible diff preview + `eval_gate_required` banner.
  - `decide`: refuse approval under `HEADLESS_MODE=true` or `--headless`; when `eval_gate_required: true` and `--decision approve`, require `--eval-verdict-file <json>` with `"accept": true`; scrub `--rationale` via `retrospective-redact.sh`; atomically update proposal frontmatter (`status: approved|rejected`, `decided_at`, `decision_rationale`) and append an `"event": "decided"` row to `audit.jsonl`.
  - `--discover`: run hermetic temp-dir self-test and print `ok`. (AC7)

## Phase 4: Cross-Harness Session-End Trigger & `SKILL.md` Completion (#12577)

- [x] **4.1** Update `plugins/soleur/hooks/stop-hook.sh` to define and invoke `maybe_trigger_retrospective` on true session-exit paths, honouring `stop_hook_active: true` from stdin JSON (zero on-disk marker files), invoking `triage-session.sh` when `transcript_path` or a sealed `.soleur/runs/*/run_health.json` is present, and keeping lines 450-467 untouched so all 210 assertions in `plugins/soleur/test/ralph-loop.test.sh` pass. (AC5)
- [x] **4.2** Update `plugins/soleur/skills/one-shot/SKILL.md` (`wc -c <= 51950`), `plugins/soleur/skills/one-shot/references/run-health-schema.md`, `plugins/soleur/skills/test-fix-loop/SKILL.md`, and `plugins/soleur/skills/ship/SKILL.md` (trimming 341 bytes at line 2983 and adding Step 3.95 so `wc -c <= 273900`) to invoke `soleur:session-retrospective-compound` after sealing `run_health.json` / before final cleanup. (AC6)
- [x] **4.3** Complete `plugins/soleur/skills/session-retrospective-compound/SKILL.md` with `<!-- soleur-cloud-mode:start -->`, canonical `soleur:engineering:research:session-retrospective-analyst` and `soleur:engineering:review:session-forensics-analyst` IDs, markdown links `[scripts/triage-session.sh](./scripts/triage-session.sh)`, `[scripts/retrospective-redact.sh](./scripts/retrospective-redact.sh)`, and `[scripts/proposal-queue.sh](./scripts/proposal-queue.sh)`, idempotent `gh label create forensics-proposal` + `--milestone "Post-MVP / Later"` instructions, and `Reviewed-Coverage: sequential-fallback` cloud-mode disclosure. (AC8)

## Phase 5: ATDD Test Suites, Shard Manifest Regen & Verification

- [x] **5.1** Create `plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh` (`chmod +x`) testing all 20+ secret/PII pattern families, `--mode file|issue|learning|glossary`, fail-closed behavior on missing/empty/symlink/binary/oversize/encoded-secret inputs, `--discover`, and Guard 1 mutation rows. (AC4)
- [x] **5.2** Create `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` (`chmod +x`) testing `triage-session.sh` across all 5 calibrated signals, `stop-hook.sh` session-end retrospective trigger and `stop_hook_active` loop safety, `proposal-queue.sh` `enqueue`/`list`/`show`/`decide`, `soleur:heal-skill` preview format, `HEADLESS_MODE=true` refusal, `soleur:eval-harness` `gated-skills.json` gating, `audit.jsonl` integrity, and Guard 2 mutation rows. (AC2, AC5, AC7)
- [x] **5.3** Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to register `retrospective-redact.test.sh` and `proposal-queue.test.sh` in `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`, and run `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline` to update `plugins/soleur/test/fixture-relative-assert.baseline.txt` for `retrospective-redact.sh` (1 → 0 sites). (AC9)
- [x] **5.4** Run full verification battery:
  - `bash plugins/soleur/skills/session-retrospective-compound/test/retrospective-redact.test.sh`
  - `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
  - `bash plugins/soleur/test/ralph-loop.test.sh`
  - `bash plugins/soleur/scripts/run-health-emit.test.sh`
  - `python3 scripts/lint-skill-body-budget.py --base origin/main`
  - `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-11-28-feat-session-retrospective-compound-children-plan.md`
  - `SOLEUR_GIT_TRIPWIRE_ALLOW=1 bun test plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
  - `python3 scripts/lint-trap-tempfile-ownership.py` (AC1–AC9)
