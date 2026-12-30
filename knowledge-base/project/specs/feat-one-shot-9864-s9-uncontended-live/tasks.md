# Tasks: Stage-0 Spike S9 Uncontended Live Verification and Closure (`#9864`)

- **Branch:** `feat-one-shot-9864-s9-uncontended-live`
- **Plan:** `knowledge-base/project/plans/2026-12-30-chore-s9-uncontended-live-verification-plan.md`
- **Issue:** `#9864` (Epic `#9842`, Tracking ADR `#9854` OPEN, `ADR-355` `status: proposed`)

## Phase 1: Pre-Flight & Uncontended Live Execution (`$0.00`)

- [ ] 1.1 Verify worktree CWD equals `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9864-s9-uncontended-live`, pinned `runsc` + `gvisor-bin/gvisor_sentry` exist under `/home/jean/.cache/soleur/runsc-release-20261226.0/`, `/data/tmp/s9-bench-ext4` exists and is empty on `ext4` (`0xef53`), `bun 1.5.0` is on PATH, `apps/web-platform/node_modules/.bin/{tsx,vitest}` exist, and `1-min loadavg < 8.0` (up to 3 bounded checks spaced via `schedule`, never a bash `sleep` loop)
- [ ] 1.2 Pre-warm Vitest caches once: `cd apps/web-platform && ./node_modules/.bin/vitest run test/s9-warm-pool-luks-spike/ --maxWorkers=1`
- [ ] 1.3 Run the non-zero-safe live capture in one shell invocation (~300 s command timeout: `run-s9-live.ts --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir /data/tmp/s9-bench-ext4 --run-id s9-local-ext4-uncontended --out "$OUT_JSON"`), printing `OUT_DIR`, `OUT_JSON`, `START_LOADAVG`, `END_LOADAVG`, `EXIT_CODE`, stderr verdict marker (`S9_CONFORMANCE_VERDICT`, `S9_CONFORMANCE_SHA256`, `PASSED=`), `sha256sum "$OUT_JSON"`, guarded `jq` summary, and `BENCH_DIR_REMAINING`; hard-stop on `EXIT_CODE=2` (`CONFIG_OR_STORAGE_GUARD_FAIL`) or `EXIT_CODE=3` (`SUBSTRATE_UNAVAILABLE`)
  - [ ] 1.3.1 Confirm `sha256sum "$OUT_JSON"` matches `S9_CONFORMANCE_SHA256` and `BENCH_DIR_REMAINING=0`
  - [ ] 1.3.2 Apply Mid-Run Contention Guard: if `END_LOADAVG` `1-min >= 8.0` (or transient `S9-7` `offlineSuiteDurationMs >= 15_000` spike) coincided with an `S9-3`/`S9-7` failure, delete `"<printed-OUT_DIR>"` and perform at most 1 bounded retry once `1-min loadavg < 8.0`

## Phase 2: Outcome Triage & CTO Ruling `T5` Edge-Case Gate

- [ ] 2.1 Extract full `S9-1`–`S9-7` measurements from `"<printed-OUT_JSON>"` via `jq` and classify into Branch A (`7/7` PASS, `exit 0`), Branch B (`bun`-ratio-only denominator edge case matching every predicate in Plan Proposed Solution §2, incl. `s9_3.{alternatingOrder,hostPersistenceVerified,inSandboxMountObserved}`, `gitCloneFileCount >= 1_000`, `iterations >= 5`, `bun.cachePinnedToExt4Workspace`, `bun.sandboxP95Ms <= 2_000`, `bun.nativeP95Ms <= 300`), or Branch C (any other uncontended failure)
- [ ] 2.2 If Branch B or Branch C, spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with verbatim `s9.warmpool.v1` metrics plus disqualifying/caveat facts (`START_LOADAVG`/`END_LOADAVG`, `gitClone`/`gitWorkingTreeCycle` margins, `bun` `nativeP50Ms`/`nativeP95Ms`/`sandboxP50Ms`/`sandboxP95Ms`/`sandboxMaxMs`/`ratioVsNativeP50`/`ratioVsNativeP95`, `tightMarginChecks`, `requires_cpx32_verification`, and CTO Ruling `T5` clause 2 precedent `S1a-2` -> CTO `R1` / `S3-2` -> CTO `T5`) and append binding **CTO Ruling `T6`** directly inside the `## Decision Classes` table of `knowledge-base/project/specs/feat-one-shot-9864-s9-uncontended-live/decision-challenges.md` (no blank line before the row, Class `technical`, Ruling starting `Ruled by CTO agent, YYYY-MM-DD: <decision> - <rationale>`, zero unescaped `|` characters)
- [ ] 2.3 Confirm `apps/web-platform/test/s9-warm-pool-luks-spike/s9-evaluator.ts` pre-run thresholds remain completely unmodified

## Phase 3: Append-Only Documentation Updates & Read-Back Cleanup

- [ ] 3.1 Update `knowledge-base/project/s9-warm-pool-luks-attach-results.md`:
  - [ ] 3.1.1 Update frontmatter `status:` line (`"phase-b-uncontended-pass-7-of-7"`, `"phase-b-uncontended-cto-t6-conditional-pass"`, or `"phase-b-uncontended-fail"`) and append Phase-B verdict blockquote (preserving Phase-A callouts, `epic`, `issue`, `adr`, `spend_usd: 0.00`)
  - [ ] 3.1.2 Append `## Phase-B Uncontended Live Verification (Run s9-local-ext4-uncontended)` with verbatim capture identity, full `S9-1`–`S9-7` scoreboard (hardened `S9-3` + hardened `S9-5`), updated Candidate 2/3/4 latency & 3-tier curve, `tightMarginChecks`, `requires_cpx32_verification`, and `0/0/0/0` teardown audit (zero deleted lines inside Phase-A sections)
  - [ ] 3.1.3 Append Phase-B discharge confirmation (and CTO Ruling `T6` if issued) under ``## Hardware-Parity Disclosure & `#9864` Discharge Criteria (CTO Ruling `T5`)`` without linking unarchived `plans/` or `specs/` files
- [ ] 3.2 Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - [ ] 3.2.1 Keep `status: proposed` on line 3 in YAML frontmatter bytes `0..1024` (no `^adr:` line anywhere in file) and keep locked `S9-1`–`S9-7` criteria table 100% verbatim
  - [ ] 3.2.2 Update the `S9` row in `#### Stage-0 Spike Status Summary` append-only with Phase-B `s9-local-ext4-uncontended` verbatim metrics, SHA-256, `requires_cpx32_verification`, and `#9864` discharge status (preserving Phase-A `s9-local-ext4-20261230` summary verbatim; use `passed`/`met`/`satisfied`/`discharged` — never `cleared`/`resolved`/`fixed`/`patched`; write `"spend approval #14941 remains unapproved"` — never `operator`/`founder`/`manually`; use `OR` not `||`, keep `#9864` off column 0, and add no links to unarchived `plans/` or `specs/` files)
  - [ ] 3.2.3 If CTO Ruling `T6` was issued, append the explicit `CTO Ruling T6` addendum immediately below the locked `S9` criteria table and update `## Cost Impacts` `S9 T1–T5` -> `S9 T1–T6`
- [ ] 3.3 Cross-check every recorded Phase-B number and 64-hex SHA-256 in both docs against `"<printed-OUT_JSON>"`, then delete `"<printed-OUT_DIR>"`

## Phase 4: Verification, Quarantine Audit & Repo Lint Gates

- [ ] 4.1 Run offline S9 Vitest suite: `cd apps/web-platform && ./node_modules/.bin/vitest run test/s9-warm-pool-luks-spike/ --maxWorkers=1` (`4/4` files, `27/27` tests PASS)
- [ ] 4.2 Run all 7 repo lint/parity checks plus pinned results-doc `markdownlint`, `technical-ruling-gate.sh --branch`, and Phase-B discoverability anchor:
  - [ ] 4.2.1 `bash scripts/markdown-lint.sh --repo-sweep`
  - [ ] 4.2.2 `./node_modules/.bin/markdownlint --config .markdownlint.json --ignore-path /dev/null knowledge-base/project/s9-warm-pool-luks-attach-results.md`
  - [ ] 4.2.3 `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - [ ] 4.2.4 `python3 -I scripts/lint-cve-safe-status.py`
  - [ ] 4.2.5 `python3 scripts/lint-credential-path-literals.py`
  - [ ] 4.2.6 `bash scripts/check-adr-ordinals.sh`
  - [ ] 4.2.7 `bash scripts/kb-drift-walker.sh | jq -e '[.findings[] | select(.source_path == "knowledge-base/project/s9-warm-pool-luks-attach-results.md" or .source_path == "knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md")] | length == 0'`
  - [ ] 4.2.8 `bash plugins/soleur/test/c4-count-parity.test.sh`
  - [ ] 4.2.9 `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh" --branch`
  - [ ] 4.2.10 `grep -nF "## Phase-B Uncontended Live Verification (Run s9-local-ext4-uncontended)" knowledge-base/project/s9-warm-pool-luks-attach-results.md`
- [ ] 4.3 Verify `head -c 1024 knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md | grep -qE '^status:\s*proposed\s*$'` exits `0` and `git diff --name-only origin/main...HEAD` touches zero files under `apps/`, `infra/`, `.github/workflows/`, `knowledge-base/operations/expenses.md`, `knowledge-base/legal/`, or `knowledge-base/engineering/architecture/diagrams/`
- [ ] 4.4 Ensure PR `#15041` body carries `Closes #9864` on its own line (per `wg-use-closes-n-in-pr-body-not-title-to`) iff Branch A (`7/7` PASS) or Branch B discharged by CTO Ruling `T6`; otherwise carry `Ref #9864` and keep `#9864` OPEN (avoiding phrases like `"does not close #9864"` in PR prose; always keep `#9854`, `#9842`, `#9773`, `#14404` OPEN); CI's required `test` check on the pushed head gates merge
