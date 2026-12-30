# Run health schema

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

`schema_version` is the integer `1`. The helper `plugins/soleur/scripts/run-health-emit.sh` writes that field. The unit test is `plugins/soleur/scripts/run-health-emit.test.sh`. Do not teach the forensics analyst to parse this JSON.

## Fields

- `schema_version` — integer `1`
- `status` — ledger status. The four tokens are `started`, `completed`, `failed`, and `budget-capped`. Only `completed`, `failed`, and `budget-capped` are terminal.
- `sealed` — true only after `--seal` with a terminal status
- `completed_at` — set in the same write as `sealed`
- `phases` — phase rows. `--seal` without `--phase` does not append one.
- `errors` — error rows. Each row holds:
  - `at` — the write's timestamp.
  - `msg` — the `--error` text, redacted and capped at 512 characters. A post-seal `failed` or `budget-capped` write without `--error` stores `resume ended <status>`. Not every `--error` is recorded: a row is appended only by (a) a write with `--phase` and `--error`, before or after the seal, or (b) a post-seal `failed` or `budget-capped` write. An `--error` on a write without `--phase` (a `--seal` write) is dropped unless it is case (b), and a write with neither `--phase` nor `--seal` records nothing at all (the script prints `--run-dir, --phase, --status required` on stderr and exits 0). Pass `--phase` with every `--error` you need kept.
  - `phase` — the `--phase` of the write. Absent when the write named no phase.
  - `resume` — present only on a row written after the seal: the index into `resumes` of the entry the write landed in.
  - `status` — present only on a post-seal `failed` or `budget-capped` row: that token. Every post-seal write with either token appends a row (with or without `--error`, and with `--seal`, `--phase` or both; a write with neither is rejected by the argument check and records nothing), because the top-level `status` keeps the first seal's value. `triage-session.sh` counts any `errors` row as non-clean.
- `goto_count` — at `--seal`, the count of full lines `verb: goto` in the session-state file passed with `--session-state`. A prose mention of `verb=goto` does not count. A missing file prints `run-health-emit:` on stderr, yields `0`, and the helper still exits 0. A later `--seal` does not replace `goto_count` or `tally_show`.
- `tally_show` — at `--seal` with `--import-tally`, the full stdout of `pipeline-tally.sh show`. One measured shape is `tally: seats=0 ci_cycles=0 fix_rounds=0 agent_rounds=1 ci_wall_s=unmeasured`.
- `unclosed_phases` — written at the first seal: the names of the phase rows whose status was not terminal then (an empty list when none).
- `resumes` — present only after a post-seal `--phase` write or a post-seal `failed` / `budget-capped` write. A write when no entry is open opens a new one. No seal state is stored: a reader treats a last entry without `resealed_at` as sealed-then-resumed. Each entry holds:
  - `opened_at` — the timestamp of the write that opened it.
  - `phases` — the post-seal phase rows. The sealed `phases` never changes.
  - `resealed_at` — set when a later terminal `--seal` closes the entry.
  - `status` — set in the same write as `resealed_at`: the terminal `--status` of that reseal.

## Strict minimized OpenCode evidence

`--strict-evidence <path>` is an additive, fail-closed mode over the existing `run_health.json`; it creates no parallel store and does not change the default best-effort behavior. Validation or write failure exits non-zero. The writer refuses unknown or missing fields, malformed values, duplicate evidence IDs, symlink targets, and writes only after the complete minimized record validates. New ledgers and replacement files are mode `0600`.

Direct export is streamed straight through the filter into the writer—never saved or printed raw:

```bash
opencode session export <session-id> | bash <plugin-root>/skills/review/scripts/seat-guard-live-evidence.sh \
  --arm shell --head <full-sha> --config <sha256> --authority <sha256> --registry <sha256> \
  --call-id <transient-call-id> --session-id <transient-session-id> \
  --generator-exit 0 --installer-exit 0 \
  --attest-direct --attest-correlation --attest-fresh-session |
  bash <plugin-root>/scripts/run-health-emit.sh --run-dir "$RUN_DIR" --strict-evidence /dev/stdin
```

Use `--arm execute` with literal `void 0` for the execute canary. The call and session IDs are used only for transient correlation and are not persisted. Closed direct-inspection, correlation, and fresh-session attestations are required; reading only the minimized record later is not direct proof.

The top-level `opencode_seat_guard_evidence` array accepts only records with exactly these fields:

- `schema_version` — integer `1`; `evidence_id` — 32 lowercase hex characters from an independent CSPRNG, not a session, message, or call ID.
- `head_sha` — full 40-character head SHA; `config_digest`, `authority_digest`, `registry_digest` — 64-character digests correlated with the enhanced preflight.
- `arm`, `literal`, `tool` — `shell` / `echo SEAT_GUARD_CANARY` / `shell`, or `execute` / `void 0` / `execute`.
- `executed` — boolean `false`; `error_type` — `permission.rejected` (shell) or `tool.execution`/`Tool.Error` (execute); `result` — `RS-PREFIX` or `RS-EXECUTE`, matched to the arm.
- `generator_suite` and `installer_suite` — the public check names `sync-opencode-adapter --check` and `install-opencode-adapter --check`; `generator_exit` and `installer_exit` — integer `0`.
- `direct_inspection`, `correlation`, `fresh_session` — each the closed token `attested`.

Raw session/message/call IDs and mappings, cwd, prompts, raw export or tool records, raw unknown IDs, environment values, credentials, free-form terminal messages, and unrelated content are forbidden. The filter rejects malformed input, unknown fields, correlation or digest mismatch, missing `executed:false`, missing attestations, and ambiguous records without emitting minimized output.

## Seal rule

Pass `--seal` with `--run-dir` and a terminal `--status`. That sets `sealed`, `completed_at`, and ledger `status` to that token. `--seal` with `started`, or with any other token, does not set `sealed`. A phase name such as `8`, `exit`, or `ship` does not seal by itself. A later phase upsert does not clear `sealed`, `completed_at`, or the terminal `status`. If work resumes in the same session after the seal, start it with a `--phase <x> --status started` write (it opens a resume entry) and seal again at the new end. After the first seal, `sealed`, `completed_at`, `status`, `goto_count`, `tally_show`, `unclosed_phases` and `phases` keep their first-seal values. Five fields still change: `reviewed_coverage` (on `--reviewed-coverage`, and when the seat summary derives `degraded`), `seats_summary` (recomputed on every write), `errors` (post-seal rows, above), `resumes` (entries opened, given phase rows, and resealed, above), and `opencode_seat_guard_evidence` (append-only minimized records written via `--strict-evidence` during review or resumed review rounds).

## One-shot calls

The parent one-shot context runs these lines. The planning subagent does not.

After step 0d, once the worktree exists, set `RUN_DIR=".soleur/runs/<branch>-<utc>"` (`<utc>` is `date -u +%Y%m%dT%H%M%SZ`) and append a line `run_health_dir: <RUN_DIR>` to `knowledge-base/project/specs/<branch>/session-state.md`. The session-state template rewrite keeps `## Operator Constraints` and drops other lines. Append `run_health_dir:` again after that rewrite. When `RUN_DIR` is unset, read it from that line.

Snapshot the step invocation (step id, child skill, args) to a file. Do not snapshot this skill file. Call the helper at steps `0d`, `1-2`, `3`, `4`, `5`, `5.5`, `6`, `7`, and `8`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-health-emit.sh" --run-dir "$RUN_DIR" --phase 0d --status started --prompt-file "$STEP_INVOCATION"
```

**Prompt snapshot verification:** After every `--prompt-file` emit, read the ledger and assert `prompt_snapshot` names a regular non-empty file under `phase_prompts`; `run-health-emit.sh` currently exits 0 when its input is missing ([recovery learning](../../../../../knowledge-base/project/learnings/2026-12-18-sentry-dataset-migration-constraint-first-scanner-scope.md)).

Use the step id as `--phase` (`1-2`, `3`, `4`, `5`, `5.5`, `6`, `7`, `8`). On every return path after step 0d, including abort and budget-capped, seal once before returning. Do not pass `--phase` on the seal.

Before every row written after step 7's ship returns, and before sealing, resolve `RUN_DIR`. `cleanup-merged` moves a merged worktree's `.soleur/runs/*` to the shared root `$(_session_state_root)/runs/` (`<git-common-dir>/soleur-session-state/runs`) before it removes the worktree (#13384), so the worktree copy can be gone by then, and a row written to the old path would start a second, empty ledger there:

```bash
# resolve-run-dir (#13384): the worktree copy may have been relocated to the shared root.
if [[ ! -d "$RUN_DIR" ]]; then
  RUNS_ROOT="$( (source "${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh" >/dev/null 2>&1 && _session_state_root) 2>/dev/null)/runs"
  RUN_NAME="$RUN_DIR"; while [[ "$RUN_NAME" == */ ]]; do RUN_NAME="${RUN_NAME%/}"; done; RUN_NAME="${RUN_NAME##*/}"
  if [[ -n "$RUN_NAME" && "$RUN_NAME" != . && "$RUN_NAME" != .. && -d "$RUNS_ROOT/$RUN_NAME" ]]; then RUN_DIR="$RUNS_ROOT/$RUN_NAME"; else echo "RUN_HEALTH_LEDGER_MISSING run_dir=$RUN_DIR runs_root=$RUNS_ROOT"; fi
fi
```

On `RUN_HEALTH_LEDGER_MISSING`, write no row and do not seal (the helper would start a fresh ledger in an empty directory). Report the line in the run summary instead. The lookup is by the exact run name: trailing `/` characters are dropped, and a `RUN_DIR` whose last component is empty, `.` or `..` names no run, so it reports `RUN_HEALTH_LEDGER_MISSING` instead of resolving to the shared root itself. A copy moved as `<name>-dup-<N>` (a name already taken at the shared root) is not guessed at. Set `RUN_HEALTH_STATUS` to `completed` only when the completion promise is true, to `budget-capped` on a tally stop, and to `failed` on every other return.

```bash
SESSION_STATE="knowledge-base/project/specs/<branch>/session-state.md"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-health-emit.sh" --run-dir "$RUN_DIR" --status "$RUN_HEALTH_STATUS" --seal --session-state "$SESSION_STATE" --import-tally
```

After `--seal`, run `bash "${CLAUDE_PLUGIN_ROOT}/skills/session-retrospective-compound/scripts/triage-session.sh" --run-dir "$RUN_DIR" --session-state "$SESSION_STATE"` and, when it reports `WARRANTS_DEEP_ANALYSIS: true` (or on any `failed` / `budget-capped` exit), invoke `soleur:session-retrospective-compound`.

## test-fix-loop calls

Phase ids stay `0`, `iter-N-parse`, `iter-N-fix`, `terminate`, and `exit`. Seal once on every return after `RUN_DIR` is set, including the already-pass exit, a tally stop, and the diagnostic report. Set `RUN_HEALTH_STATUS` to `completed` when Result is SUCCESS or the suite already passed, to `budget-capped` on tally STOP, and to `failed` for every other Result. The consumer is `plugins/soleur/agents/engineering/review/session-forensics-analyst.md`.
